-- User commands. Everything else is automatic: the filetype comes from
-- ftdetect, and ftplugin/tdm.lua turns on highlighting, folding and the
-- language server for each Tandem buffer.

vim.api.nvim_create_user_command('TandemFormat', function()
  require('tandem').format_buffer(0)
end, { desc = 'Format the buffer with tandem fmt' })

vim.api.nvim_create_user_command('TandemInfo', function()
  local tandem = require('tandem')
  local buf = vim.api.nvim_get_current_buf()
  local parser_ok = pcall(vim.treesitter.get_parser, buf, 'tandem')
  local clients = vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' })
  print(string.format(
    'filetype=%s language=tandem parser=%s lsp=%s formatter=%s',
    vim.bo[buf].filetype,
    parser_ok and 'active' or 'missing',
    #clients > 0 and 'running' or 'off',
    tandem.formatter_command_string()
  ))
end, { desc = 'Report the Tandem features active in this buffer' })
