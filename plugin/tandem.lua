-- User commands, and nothing else at startup. The filetype comes from
-- ftdetect/, and ftplugin/tdm.lua turns on highlighting, folding and the
-- language server for each Tandem buffer, so requiring this plugin outside a
-- Tandem repository costs nothing.
--
-- Guarded because a plugin manager may load this file in a session where the
-- module is not on the runtime path yet.

if vim.g.loaded_tandem_nvim then
  return
end
vim.g.loaded_tandem_nvim = true

local ok, tandem = pcall(require, 'tandem')
if not ok then
  return
end
local compat = require('tandem.compat')

vim.api.nvim_create_user_command('TandemFormat', function(opts)
  if opts.range and opts.range > 0 then
    tandem.format_buffer(0, opts.line1, opts.line2)
  else
    tandem.format_buffer(0)
  end
end, { desc = 'Format the buffer or range with tandem fmt', range = true })

vim.api.nvim_create_user_command('TandemInfo', function()
  local buf = vim.api.nvim_get_current_buf()
  local parser_ok = pcall(vim.treesitter.get_parser, buf, 'tandem')
  local clients = compat.lsp_clients({ bufnr = buf, name = 'tdm-lsp' })
  print(string.format(
    'filetype=%s language=tandem parser=%s lsp=%s formatter=%s',
    vim.bo[buf].filetype,
    parser_ok and 'active' or 'missing',
    #clients > 0 and 'running' or 'off',
    tandem.formatter_command_string()
  ))
end, { desc = 'Report the Tandem features active in this buffer' })
