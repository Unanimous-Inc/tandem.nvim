-- Tandem support for Neovim: filetype, tree-sitter highlighting/folding, a
-- formatter hook and the tdm-lsp language server.
--
-- Nothing here rewrites an existing config. The plugin lives in its own package
-- directory (scripts/install.fish puts it there), the filetype is registered by
-- ftdetect/tdm.lua, and every feature degrades on its own: no parser means no
-- highlighting, no `tandem` binary means no diagnostics and no formatting.

local M = {}

M.config = {
  -- Format the buffer on write. Off by default: `:TandemFormat` and `gq` are
  -- always there, and a save hook is a preference rather than a default.
  format_on_save = false,
  -- Start tdm-lsp when a Tandem file is opened.
  lsp = true,
  -- Command for the formatter, as a list. Default: bin/tdm-fmt from this plugin
  -- on $PATH, otherwise this plugin's own copy.
  formatter = nil,
  -- Command for the language server, as a list.
  lsp_command = nil,
}

local function plugin_root()
  local source = debug.getinfo(1, 'S').source:sub(2)
  return vim.fn.fnamemodify(source, ':h:h:h')
end

local function executable(name)
  return vim.fn.executable(name) == 1
end

function M.formatter_command()
  if M.config.formatter then
    return M.config.formatter
  end
  if vim.env.TANDEM_FMT then
    return { vim.env.TANDEM_FMT }
  end
  if executable('tdm-fmt') then
    return { 'tdm-fmt' }
  end
  return { plugin_root() .. '/bin/tdm-fmt' }
end

function M.formatter_command_string()
  return table.concat(M.formatter_command(), ' ')
end

function M.lsp_command()
  if M.config.lsp_command then
    return M.config.lsp_command
  end
  if executable('tdm-lsp') then
    return { 'tdm-lsp' }
  end
  if executable('node') then
    return { 'node', plugin_root() .. '/bin/tdm-lsp.mjs' }
  end
  return nil
end

-- Runs the formatter over the whole buffer and keeps the cursor where it was.
-- The text goes through `tdm-fmt`, which is `tandem fmt` over stdin/stdout.
function M.format_buffer(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local command = M.formatter_command()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local output = vim.fn.systemlist(command, lines)
  if vim.v.shell_error ~= 0 then
    vim.notify('tdm-fmt exited ' .. vim.v.shell_error, vim.log.levels.ERROR)
    return false
  end
  if output[1] == '' then
    table.remove(output, 1)
  end
  local view = vim.fn.winsaveview()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, output)
  vim.fn.winrestview(view)
  return true
end

-- `formatexpr` for gq and :[range]format.
function M.format_expr()
  M.format_buffer(0)
  return 1
end

local started = {}

function M.start_lsp(buf)
  if not M.config.lsp or started[buf] then
    return
  end
  local command = M.lsp_command()
  if not command then
    return
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == '' then
    return
  end
  started[buf] = true
  vim.lsp.start({
    name = 'tdm-lsp',
    cmd = command,
    root_dir = vim.fs.root(buf, { '.git', 'package.tdm' }) or vim.fs.dirname(name),
  }, { bufnr = buf })
end

-- Conform.nvim reads its formatters from a table; this adds Tandem to it when
-- conform is installed, so `formatters_by_ft = { tdm = { 'tandem' } }` works
-- without the user writing a formatter function.
local function register_conform()
  local ok, conform = pcall(require, 'conform')
  if not ok or type(conform.formatters) ~= 'table' then
    return
  end
  conform.formatters.tandem = {
    command = M.formatter_command()[1],
    args = { unpack(M.formatter_command(), 2) },
    stdin = true,
  }
end

function M.attach(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf

  vim.treesitter.language.register('tandem', 'tdm')
  if pcall(vim.treesitter.start, buf, 'tandem') then
    vim.bo[buf].syntax = ''
  end

  register_conform()
  M.start_lsp(buf)

  if M.config.format_on_save then
    local group = vim.api.nvim_create_augroup('tandem_format_' .. buf, { clear = true })
    vim.api.nvim_create_autocmd('BufWritePre', {
      group = group,
      buffer = buf,
      callback = function()
        M.format_buffer(buf)
      end,
    })
  end
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend('force', M.config, opts or {})
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == 'tdm' then
      M.attach(buf)
    end
  end
end

return M
