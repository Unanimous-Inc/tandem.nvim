-- Tandem support for Neovim: filetype, tree-sitter highlighting/folding, a
-- formatter hook and the tdm-lsp language server.
--
-- Nothing here rewrites an existing config. The plugin is installed into
-- Neovim's site runtime directory, the filetype comes from ftdetect/tdm.lua,
-- and every feature degrades on its own: no parser means no highlighting, no
-- `tandem` binary means no diagnostics and no formatting, and the file still
-- opens and edits.
--
-- Where the compiler is looked for, in this order:
--   1. setup({ compiler = ... })
--   2. $TANDEM_BIN
--   3. vim.g.tandem_bin
--   4. the `tandem` binary on $PATH
--   5. the checkout paths this plugin's own tests use
-- The formatter and the language server are found the same way, and
-- :checkhealth tandem prints which one was used.

local compat = require('tandem.compat')

local M = {}

M.config = {
  -- Format the buffer on write. Off by default: `:TandemFormat` and `gq` are
  -- always there, and a save hook is a preference rather than a default.
  format_on_save = false,
  -- Start tdm-lsp when a Tandem file is opened.
  lsp = true,
  -- Formatter command, as a list. Default: tdm-fmt on $PATH, else this plugin's
  -- own copy.
  formatter = nil,
  -- Language server command, as a list.
  lsp_command = nil,
  -- The tandem compiler itself, if it is somewhere unusual.
  compiler = nil,
}

local function plugin_root()
  local source = debug.getinfo(1, 'S').source:sub(2)
  return vim.fn.fnamemodify(source, ':h:h:h')
end

local function executable(name)
  return vim.fn.executable(name) == 1
end

local function first_executable(candidates)
  for _, candidate in ipairs(candidates) do
    if candidate and candidate ~= '' and executable(candidate) then
      return candidate
    end
  end
end

-- The compiler binary, without running it.
function M.compiler_path()
  if M.config.compiler then
    return M.config.compiler
  end
  if vim.env.TANDEM_BIN and vim.env.TANDEM_BIN ~= '' then
    return vim.env.TANDEM_BIN
  end
  if vim.g.tandem_bin and vim.g.tandem_bin ~= '' then
    return vim.g.tandem_bin
  end
  local on_path = vim.fn.exepath('tandem')
  if on_path ~= '' then
    return on_path
  end
  return first_executable({
    vim.fn.expand('~/projects/tandem/bin/tandem'),
    vim.fn.expand('~/Projects/tandem/bin/tandem'),
    vim.fn.expand('~/.capy/projects/tandem/tandem/bin/tandem'),
    vim.fn.expand('~/tandem/bin/tandem'),
  })
end

function M.formatter_command()
  if M.config.formatter then
    return M.config.formatter
  end
  if vim.env.TANDEM_FMT and vim.env.TANDEM_FMT ~= '' then
    return { vim.env.TANDEM_FMT }
  end
  if executable('tdm-fmt') then
    return { 'tdm-fmt' }
  end
  return { plugin_root() .. '/bin/tdm-fmt' }
end

-- Where that formatter came from, for :checkhealth.
function M.formatter_source()
  if M.config.formatter then
    return 'from setup()'
  end
  if vim.env.TANDEM_FMT and vim.env.TANDEM_FMT ~= '' then
    return 'from $TANDEM_FMT'
  end
  if executable('tdm-fmt') then
    return 'on $PATH'
  end
  return 'bundled with the plugin'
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

-- Runs the formatter over the whole buffer, or over lines `first`..`last`
-- (1-based, inclusive), and keeps the cursor where it was. The text goes
-- through `tdm-fmt`, which is `tandem fmt` over stdin/stdout.
function M.format_buffer(buf, first, last)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if not vim.bo[buf].modifiable then
    vim.notify('tandem: buffer is not modifiable', vim.log.levels.ERROR)
    return false
  end
  local total = vim.api.nvim_buf_line_count(buf)
  first = math.max(1, math.min(first or 1, total))
  last = math.max(first, math.min(last or total, total))
  local command = M.formatter_command()
  if type(command) ~= 'table' or #command == 0 or vim.fn.executable(command[1]) ~= 1 then
    local name = type(command) == 'table' and (command[1] or '') or tostring(command)
    vim.notify('tandem: formatter not executable: ' .. name, vim.log.levels.ERROR)
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(buf, first - 1, last, false)
  local ok, output = pcall(vim.fn.systemlist, command, lines)
  if not ok then
    vim.notify('tandem: formatter failed: ' .. tostring(output), vim.log.levels.ERROR)
    return false
  end
  if vim.v.shell_error ~= 0 then
    vim.notify('tdm-fmt exited ' .. vim.v.shell_error, vim.log.levels.ERROR)
    return false
  end
  if #output == 0 and not (#lines == 1 and lines[1] == '') then
    vim.notify('tandem: formatter produced no output', vim.log.levels.ERROR)
    return false
  end
  if vim.deep_equal(output, lines) then
    return true
  end
  local current = vim.api.nvim_get_current_buf()
  local view = buf == current and vim.fn.winsaveview() or nil
  vim.api.nvim_buf_set_lines(buf, first - 1, last, false, output)
  if view then
    vim.fn.winrestview(view)
  end
  return true
end

-- `formatexpr` for gq. Vim passes the range in v:lnum and v:count, and falls
-- back to its own text reflow when this returns non-zero, so it always
-- returns 0: the formatter either handled the range or reported its failure.
function M.format_expr()
  local lnum = vim.v.lnum
  local count = vim.v.count
  if lnum and lnum > 0 then
    M.format_buffer(0, lnum, lnum + math.max(count or 1, 1) - 1)
  else
    M.format_buffer(0)
  end
  return 0
end

local started = {}

function M.start_lsp(buf)
  if not M.config.lsp then
    return
  end
  local existing = started[buf]
  if existing and vim.lsp.get_client_by_id(existing) then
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
  started[buf] = vim.lsp.start({
    name = 'tdm-lsp',
    cmd = command,
    root_dir = compat.fs_root(buf, { '.git', 'package.tdm' }) or vim.fs.dirname(name),
  }, { bufnr = buf })
end

local INFO_FIELDS = {
  'filetype',
  'language',
  'parser',
  'lsp',
  'lsp_command',
  'formatter',
  'formatter_source',
  'compiler',
}

-- What :TandemInfo reports, as a table so tests and callers can read one field
-- without parsing the printed line.
function M.info(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local parser_ok = pcall(vim.treesitter.get_parser, buf, 'tandem')
  local clients = compat.lsp_clients({ bufnr = buf, name = 'tdm-lsp' })
  local lsp_command = M.lsp_command()
  local lsp_state
  local lsp_command_text
  if not M.config.lsp then
    lsp_state = 'off'
    lsp_command_text = 'off'
  elseif not lsp_command then
    lsp_state = 'missing'
    lsp_command_text = 'missing'
  else
    lsp_state = #clients > 0 and 'running' or 'not started'
    lsp_command_text = table.concat(lsp_command, ' ')
  end
  local compiler = M.compiler_path()
  return {
    filetype = vim.bo[buf].filetype,
    language = 'tandem',
    parser = parser_ok and 'active' or 'missing',
    lsp = lsp_state,
    lsp_command = lsp_command_text,
    formatter = M.formatter_command_string(),
    formatter_source = M.formatter_source(),
    compiler = (compiler and compiler ~= '') and compiler or 'missing',
  }
end

function M.info_string(buf)
  local info = M.info(buf)
  local parts = {}
  for _, key in ipairs(INFO_FIELDS) do
    parts[#parts + 1] = key .. '=' .. tostring(info[key])
  end
  return table.concat(parts, ' ')
end

-- A compact statusline component: `%{v:lua.require'tandem'.statusline()}`.
-- Empty outside Tandem buffers so it can be added to a global statusline.
function M.statusline(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].filetype ~= 'tdm' then
    return ''
  end
  local parts = { 'tdm' }
  if #compat.lsp_clients({ bufnr = buf, name = 'tdm-lsp' }) > 0 then
    parts[#parts + 1] = 'lsp'
  end
  local formatter = M.formatter_command()
  if type(formatter) == 'table' and formatter[1] and vim.fn.executable(formatter[1]) == 1 then
    parts[#parts + 1] = 'fmt'
  end
  if not pcall(vim.treesitter.get_parser, buf, 'tandem') then
    parts[#parts + 1] = '!parser'
  end
  local compiler = M.compiler_path()
  if not compiler or compiler == '' or vim.fn.executable(compiler) ~= 1 then
    parts[#parts + 1] = '!compiler'
  end
  return table.concat(parts, ' ')
end

-- Conform.nvim reads its formatters from a table; this adds Tandem to it when
-- conform is installed, so `formatters_by_ft = { tdm = { 'tandem' } }` works
-- without the user writing a formatter function.
local function register_conform()
  local ok, conform = pcall(require, 'conform')
  if not ok or type(conform.formatters) ~= 'table' then
    return
  end
  local command = M.formatter_command()
  conform.formatters.tandem = {
    command = command[1],
    args = { unpack(command, 2) },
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

  local group_name = 'tandem_format_' .. buf
  if M.config.format_on_save then
    local group = vim.api.nvim_create_augroup(group_name, { clear = true })
    vim.api.nvim_create_autocmd('BufWritePre', {
      group = group,
      buffer = buf,
      callback = function()
        M.format_buffer(buf)
      end,
    })
    vim.api.nvim_create_autocmd('BufDelete', {
      buffer = buf,
      once = true,
      callback = function()
        pcall(vim.api.nvim_del_augroup_by_name, group_name)
      end,
    })
  else
    pcall(vim.api.nvim_del_augroup_by_name, group_name)
  end
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend('force', M.config, opts or {})
  if not M.config.lsp then
    for _, client in ipairs(compat.lsp_clients({ name = 'tdm-lsp' })) do
      client:stop(true)
    end
    started = {}
  end
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == 'tdm' then
      M.attach(buf)
    end
  end
end

return M
