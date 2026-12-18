-- Quieter completion while writing prose.
-- In Markdown the suggestion menu (snippets like "time", "WARNING", words…) stays
-- hidden while you type, except after `[[` (note links) or `#` (tags), where
-- obsidian.nvim suggests notes and tags. <C-space> still opens it on demand.
-- <leader>uk toggles full suggestions in Markdown on and off. Other filetypes are unchanged.
vim.g.markdown_suggestions = false

local function quiet()
  return vim.bo.filetype == "markdown" and not vim.g.markdown_suggestions
end

return {
  "saghen/blink.cmp",
  init = function()
    LazyVim.on_very_lazy(function()
      Snacks.toggle({
        name = "Markdown Suggestions",
        get = function()
          return vim.g.markdown_suggestions
        end,
        set = function(state)
          vim.g.markdown_suggestions = state
          require("blink.cmp").hide()
        end,
      }):map("<leader>uk")
    end)
  end,
  opts = {
    completion = {
      menu = {
        auto_show = function(ctx)
          if not quiet() then
            return true
          end
          local before = ctx.line:sub(1, ctx.cursor[2])
          return before:match("%[%[[^%]]*$") ~= nil or before:match("#[%w_/-]*$") ~= nil
        end,
      },
      -- no inline grey preview text while quiet either
      ghost_text = {
        enabled = function()
          return vim.g.ai_cmp and not quiet()
        end,
      },
    },
  },
}
