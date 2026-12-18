-- Compendium vault (a Quartz site). New notes get their frontmatter from the
-- same Templater templates Obsidian uses (content/templates/tpl-*.md), picked by
-- folder the same way Templater's "folder templates" setting picks them.
-- Neovim can't run Templater's JavaScript, so this reads each template's
-- frontmatter block and fills in the title, date and chapter number itself.
local vault = vim.fn.expand("~/Documents/GitHub/compendium-of-the-mind")
local templater_settings = vault .. "/.obsidian/plugins/templater-obsidian/data.json"

-- Highest `chapter:` among the notes in a story folder, plus one.
local function next_chapter(dir)
  local max = 0
  for name, kind in vim.fs.dir(dir) do
    if kind == "file" and name:match("%.md$") then
      local f = io.open(dir .. "/" .. name)
      if f then
        local fm = (f:read(4096) or ""):match("^%-%-%-\r?\n(.-)\r?\n%-%-%-")
        f:close()
        local n = fm and tonumber(("\n" .. fm):match("\nchapter:%s*(%d+)"))
        if n and n > max then
          max = n
        end
      end
    end
  end
  return max + 1
end

local function read_templater_settings()
  local ok, settings = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(templater_settings), "\n"))
  end)
  return ok and settings or {}
end

-- Templater's folder templates: { { folder = "content/posts", template = "content/templates/tpl-post.md" }, ... }
local function folder_templates()
  return read_templater_settings().folder_templates or {}
end

-- Templater's "Excluded folders": new files there never get a template
-- (e.g. content/folio/Books, where Media DB writes its own book notes).
local function is_excluded(rel)
  for _, ex in ipairs(read_templater_settings().ignore_folders_on_creation or {}) do
    local folder = (ex.folder or ""):gsub("/$", "")
    if folder ~= "" and (rel == folder or vim.startswith(rel, folder .. "/")) then
      return true
    end
  end
  return false
end

-- The Templater template for a file: the deepest matching folder in Templater's settings.
local function template_for(rel)
  if is_excluded(rel) then
    return nil
  end
  local best, best_len = nil, -1
  for _, ft in ipairs(folder_templates()) do
    if vim.startswith(rel, ft.folder .. "/") and #ft.folder > best_len then
      best, best_len = ft.template, #ft.folder
    end
  end
  -- tpl-story hands chapters (stories/<Series>/<file>.md, not index.md) to tpl-chapter.
  if best and best:match("tpl%-story%.md$") then
    local depth = #vim.split(rel, "/", { plain = true }) - 2 -- 1 = stories/X.md
    if depth >= 2 and vim.fn.fnamemodify(rel, ":t:r") ~= "index" then
      best = best:gsub("tpl%-story%.md$", "tpl-chapter.md")
    end
  end
  return best
end

-- moment.js date format (as in tp.date.now("YYYY-MM-DD")) -> os.date format.
local function moment_date(fmt)
  for from, to in pairs({ YYYY = "%%Y", MM = "%%m", DD = "%%d", HH = "%%H", mm = "%%M", ss = "%%S" }) do
    fmt = fmt:gsub(from, to)
  end
  return os.date(fmt)
end

local function fill_new_file(buf)
  local path = vim.fs.normalize(vim.api.nvim_buf_get_name(buf))
  if vim.api.nvim_buf_line_count(buf) > 1 or vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] ~= "" then
    return -- only fill empty files
  end
  local tpl = template_for(path:sub(#vault + 2))
  if not tpl or vim.fn.filereadable(vault .. "/" .. tpl) == 0 then
    return
  end

  -- The template's frontmatter block, wherever it sits (plain, or inside the JS).
  local text = table.concat(vim.fn.readfile(vault .. "/" .. tpl), "\n")
  local fm = text:match("%-%-%-\r?\n(.-)\r?\n%-%-%-")
  if not fm then
    return
  end

  local stem = vim.fn.fnamemodify(path, ":t:r")
  local title = stem
  if stem == "index" then
    title = vim.fn.fnamemodify(path, ":h:t") -- a folder's index is titled after the folder
  elseif tpl:match("tpl%-chapter%.md$") then
    title = stem:gsub("^%d+%s*[-–.]%s*", "") -- "03 - The Fall" -> "The Fall"
  end

  -- Fill each Templater expression: <% ... %> or ${ ... }.
  local function fill(expr)
    local date_fmt = expr:match('tp%.date%.now%(%s*"([^"]*)"')
    if date_fmt then
      return moment_date(date_fmt)
    elseif expr:match("title") then
      return (title:gsub('"', '\\"'))
    elseif expr:match("chapter") then
      return tostring(next_chapter(vim.fs.dirname(path)))
    end
  end
  fm = fm:gsub("<%%[-_]?%s*(.-)%s*[-_]?%%>", fill):gsub("%${(.-)}", fill)

  local lines = vim.split("---\n" .. fm .. "\n---\n", "\n", { plain = true })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_win_set_cursor(0, { #lines, 0 })
end

local function safe_filename(name)
  return (vim.trim(name):gsub('[\\/:*?"<>|#^%[%]]', ""))
end

-- Keep filenames readable ("My Post.md") instead of random zettel ids.
local function title_filename(title)
  if title and vim.trim(title) ~= "" then
    return safe_filename(title)
  end
  return "Untitled " .. os.date("%Y-%m-%d %H%M%S")
end

-- <leader>on: pick a folder that has a template, type a title, and open the new note.
-- Opening it triggers the BufNewFile autocmd below, which fills in the template.
-- (LazyVim creates a new series folder when the file is first saved.)
local function new_note()
  local items = {}
  for _, ft in ipairs(folder_templates()) do
    local is_stories = ft.template:match("tpl%-story%.md$") ~= nil
    local root = vault .. "/" .. ft.folder
    table.insert(items, { dir = root, label = ft.folder:gsub("^content/", "") })
    local subdirs = {}
    for name, kind in vim.fs.dir(root, { depth = 4 }) do
      if kind == "directory" and not name:match("^%.") and not is_excluded(ft.folder .. "/" .. name) then
        table.insert(subdirs, name)
      end
    end
    table.sort(subdirs)
    for _, name in ipairs(subdirs) do
      local dir = root .. "/" .. name
      local is_series = is_stories and not name:find("/")
      table.insert(items, {
        dir = dir,
        label = (ft.folder .. "/" .. name):gsub("^content/", ""),
        series = is_series,
        note = is_series and ("next: chapter " .. next_chapter(dir)) or nil,
      })
    end
    if is_stories then
      table.insert(items, { dir = root, label = ft.folder:gsub("^content/", "") .. "/", new_series = true, note = "new series" })
    end
  end

  vim.ui.select(items, {
    prompt = "New note in",
    format_item = function(item)
      return item.note and (item.label .. "   (" .. item.note .. ")") or item.label
    end,
  }, function(item)
    if not item then
      return
    end
    local prompt = item.new_series and "Series name: " or item.series and "Chapter title: " or "Title: "
    vim.ui.input({ prompt = prompt }, function(title)
      if not title or vim.trim(title) == "" then
        return
      end
      local name = safe_filename(title)
      local path
      if item.new_series then
        path = item.dir .. "/" .. name .. "/index.md" -- the series' landing page
      elseif item.series then
        path = string.format("%s/%02d - %s.md", item.dir, next_chapter(item.dir), name)
      else
        path = item.dir .. "/" .. name .. ".md"
      end
      if vim.fn.filereadable(path) == 1 then
        vim.notify(vim.fn.fnamemodify(path, ":t") .. " already exists: opening it", vim.log.levels.WARN)
      end
      vim.cmd.edit(vim.fn.fnameescape(path))
    end)
  end)
end

return {
  {
    "obsidian-nvim/obsidian.nvim",
    version = "*", -- use latest release, remove to use latest commit
    -- Load at startup. Without this, the `keys` entry below makes lazy.nvim hold
    -- obsidian.nvim back until <leader>on is pressed (no footer, links, etc. before that).
    lazy = false,
    keys = {
      { "<leader>on", new_note, desc = "New note (from template)" },
    },
    init = function()
      -- A new (or empty) note under content/ gets its folder's template:
      -- :e content/posts/Foo.md, or a file made from the file explorer.
      vim.api.nvim_create_autocmd({ "BufNewFile", "BufReadPost" }, {
        group = vim.api.nvim_create_augroup("compendium_templates", { clear = true }),
        pattern = vault .. "/content/*.md",
        callback = function(ev)
          fill_new_file(ev.buf)
        end,
      })
    end,
    ---@module 'obsidian'
    ---@type obsidian.config
    opts = {
      legacy_commands = false, -- this will be removed in 4.0.0
      workspaces = {
        { name = "compendium", path = vault },
        { name = "letters", path = "~/Documents/The Letters of a Love Grieved" },
      },
      -- Don't let obsidian.nvim add id/aliases to notes on save: Quartz reads this frontmatter.
      frontmatter = { enabled = false },
      note_id_func = title_filename,
    },
  },
  { -- name the <leader>o group in LazyVim's key menu
    "folke/which-key.nvim",
    optional = true,
    opts = { spec = { { "<leader>o", group = "obsidian" } } },
  },
}
