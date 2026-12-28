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
  -- Formatter command, as a list or a path string. Default: tdm-fmt on $PATH,
  -- else this plugin's own copy.
  formatter = nil,
  -- Language server command, as a list or a path string.
  lsp_command = nil,
  -- The tandem compiler itself, if it is somewhere unusual.
  compiler = nil,
  -- Text objects (af/if, ac/ic, a/) over the tree-sitter tree.
  textobjects = true,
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

local function command_list(value)
  if type(value) == 'string' then
    if value == '' then
      return nil
    end
    return { value }
  end
  if type(value) == 'table' then
    return value
  end
  return nil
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
  local configured = command_list(M.config.formatter)
  if configured then
    return configured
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
  if command_list(M.config.formatter) then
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
  local configured = command_list(M.config.lsp_command)
  if configured then
    return configured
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
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if not M.config.lsp then
    return nil, 'tandem: language server is disabled (lsp = false)'
  end
  local existing = started[buf]
  if existing and vim.lsp.get_client_by_id(existing) then
    return existing
  end
  local command = M.lsp_command()
  if not command then
    return nil, 'tandem: no language server command found'
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == '' then
    return nil, 'tandem: buffer has no file name'
  end
  started[buf] = vim.lsp.start({
    name = 'tdm-lsp',
    cmd = command,
    root_dir = compat.fs_root(buf, { '.git', 'package.tdm' }) or vim.fs.dirname(name),
  }, { bufnr = buf })
  return started[buf]
end

function M.stop_lsp(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local stopped = false
  for _, client in ipairs(compat.lsp_clients({ bufnr = buf, name = 'tdm-lsp' })) do
    client:stop(true)
    stopped = true
  end
  started[buf] = nil
  return stopped
end

function M.restart_lsp(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if not M.config.lsp then
    return false, 'tandem: language server is disabled (lsp = false)'
  end
  if not M.lsp_command() then
    return false, 'tandem: no language server command found'
  end
  M.stop_lsp(buf)
  local id, err = M.start_lsp(buf)
  if not id then
    return false, err
  end
  return id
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

local function compiler_or_error()
  local compiler = M.compiler_path()
  if not compiler or compiler == '' then
    return nil,
      'tandem: compiler not found; set $TANDEM_BIN, put tandem on $PATH, or set setup({ compiler = ... })'
  end
  if vim.fn.executable(compiler) ~= 1 then
    return nil, 'tandem: compiler not executable: ' .. compiler
  end
  return compiler
end

local function saved_buffer_file(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local name = vim.api.nvim_buf_get_name(buf)
  if name == '' or vim.bo[buf].modified then
    return nil, 'tandem: save the buffer before running it'
  end
  return name
end

function M.run_command(buf, args)
  local file, err = saved_buffer_file(buf)
  if not file then
    return nil, err
  end
  local compiler, compiler_err = compiler_or_error()
  if not compiler then
    return nil, compiler_err
  end
  local command = { compiler, 'run', file }
  if args and #args > 0 then
    command[#command + 1] = '--'
    for _, arg in ipairs(args) do
      command[#command + 1] = arg
    end
  end
  return command
end

function M.test_command(buf, args)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local compiler, err = compiler_or_error()
  if not compiler then
    return nil, err
  end
  local name = vim.api.nvim_buf_get_name(buf)
  local cwd
  if name ~= '' then
    cwd = compat.fs_root(buf, { '.git', 'package.tdm' }) or vim.fs.dirname(name)
  else
    cwd = vim.fn.getcwd()
  end
  local command = { compiler, 'test' }
  for _, arg in ipairs(args or {}) do
    command[#command + 1] = arg
  end
  return command, cwd
end

function M.build_command(buf, args)
  local file, err = saved_buffer_file(buf)
  if not file then
    return nil, err
  end
  local compiler, compiler_err = compiler_or_error()
  if not compiler then
    return nil, compiler_err
  end
  local command = { compiler, 'build' }
  for _, arg in ipairs(args or {}) do
    command[#command + 1] = arg
  end
  command[#command + 1] = file
  return command
end

local function compiler_output_command(kind, buf, args)
  local file, err = saved_buffer_file(buf)
  if not file then
    return nil, err
  end
  local compiler, compiler_err = compiler_or_error()
  if not compiler then
    return nil, compiler_err
  end
  local command = { compiler, kind }
  for _, arg in ipairs(args or {}) do
    command[#command + 1] = arg
  end
  command[#command + 1] = file
  return command
end

function M.ir_command(buf, args)
  return compiler_output_command('ir', buf, args)
end

function M.asm_command(buf, args)
  return compiler_output_command('asm', buf, args)
end

local function show_scratch(kind, name, lines)
  vim.cmd('botright new')
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = 'tandem-' .. kind
  vim.api.nvim_buf_set_name(buf, name)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  return buf
end

local function run_output(kind, buf, args)
  local command, err = compiler_output_command(kind, buf, args)
  if not command then
    return false, err
  end
  local shell = { 'sh', '-c', 'exec "$@" 2>&1', 'sh' }
  for _, part in ipairs(command) do
    shell[#shell + 1] = part
  end
  local output = vim.fn.systemlist(shell)
  if vim.v.shell_error ~= 0 then
    return false,
      'tandem: ' .. kind .. ' exited ' .. vim.v.shell_error .. ': ' .. table.concat(output, '\n')
  end
  if #output == 0 then
    return false, 'tandem: ' .. kind .. ' produced no output'
  end
  return show_scratch(
    kind,
    'tandem-' .. kind .. '://' .. vim.fn.fnamemodify(command[#command], ':t'),
    output
  )
end

function M.ir(buf, args)
  return run_output('ir', buf, args)
end

function M.asm(buf, args)
  return run_output('asm', buf, args)
end

-- The package directory for a buffer: the nearest ancestor holding a
-- package.tdm, else the buffer's own directory.
function M.package_root(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local root = compat.fs_root(buf, { 'package.tdm' })
  if root then
    return root
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == '' then
    return nil
  end
  return vim.fs.dirname(name)
end

function M.pkg_command(buf, args)
  local compiler, compiler_err = compiler_or_error()
  if not compiler then
    return nil, compiler_err
  end
  local dir = M.package_root(buf)
  if not dir then
    return nil, 'tandem: no package directory for this buffer'
  end
  local command = { compiler, 'pkg' }
  for _, arg in ipairs(args or {}) do
    command[#command + 1] = arg
  end
  command[#command + 1] = dir
  return command, dir
end

local function pkg_errors(lines)
  local items = {}
  for _, line in ipairs(lines or {}) do
    local file, lnum, text = line:match('^(.+):(%d+): (.*)$')
    if file then
      items[#items + 1] = { filename = file, lnum = tonumber(lnum), text = text, type = 'E' }
    else
      local path_only, rest = line:match('^([^:]+%.tdm): (.*)$')
      if path_only then
        items[#items + 1] = { filename = path_only, text = rest, type = 'E' }
      elseif line ~= '' then
        items[#items + 1] = { text = line, type = 'E' }
      end
    end
  end
  return items
end

function M.pkg(buf, args)
  local command, dir = M.pkg_command(buf, args)
  if not command then
    return false, dir
  end
  local shell = { 'sh', '-c', 'exec "$@" 2>&1', 'sh' }
  for _, part in ipairs(command) do
    shell[#shell + 1] = part
  end
  local output = vim.fn.systemlist(shell)
  local code = vim.v.shell_error
  if code ~= 0 then
    vim.fn.setqflist({}, ' ', { title = 'TandemPkg', items = pkg_errors(output) })
    local detail = table.concat(output, '\n')
    return false, 'tandem pkg exited ' .. code .. (detail ~= '' and (': ' .. detail) or '')
  end
  return show_scratch('pkg', 'tandem-pkg://' .. dir, output)
end

-- The REPL is a terminal running `tandem repl`, so the line-at-a-time session
-- the compiler already speaks runs in a Neovim buffer: what is typed at the
-- prompt is compiled with everything before it, and :TandemReplSend sends the
-- current line or a range from a Tandem buffer.
local repl_session = { job = nil, buf = nil }

local function live_repl()
  local buf = repl_session.buf
  if not (buf and vim.api.nvim_buf_is_valid(buf) and repl_session.job) then
    return nil
  end
  return buf
end

function M.repl_command(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local compiler, compiler_err = compiler_or_error()
  if not compiler then
    return nil, compiler_err
  end
  local cwd = M.package_root(buf) or vim.fn.getcwd()
  return { compiler, 'repl' }, cwd
end

function M.repl_buf()
  return live_repl()
end

function M.repl_start(buf)
  local running = live_repl()
  if running then
    local win = vim.fn.bufwinid(running)
    if win ~= -1 then
      vim.api.nvim_set_current_win(win)
    end
    return running
  end
  local command, cwd = M.repl_command(buf)
  if not command then
    return nil, cwd
  end
  vim.cmd('botright new')
  local repl_buf = vim.api.nvim_get_current_buf()
  vim.bo[repl_buf].swapfile = false
  vim.bo[repl_buf].bufhidden = 'wipe'
  local job = vim.fn.termopen(command, {
    cwd = cwd,
    on_exit = function()
      if repl_session.buf == repl_buf then
        repl_session.buf = nil
        repl_session.job = nil
      end
    end,
  })
  if job <= 0 then
    pcall(vim.api.nvim_buf_delete, repl_buf, { force = true })
    return nil, 'tandem: could not start ' .. command[1] .. ' repl'
  end
  vim.api.nvim_buf_set_name(repl_buf, 'tandem-repl://' .. cwd)
  vim.bo[repl_buf].filetype = 'tandem-repl'
  repl_session.buf = repl_buf
  repl_session.job = job
  vim.cmd('startinsert')
  return repl_buf
end

function M.repl_send(lines)
  local repl_buf = live_repl()
  if not repl_buf then
    return false, 'tandem: no REPL is running; :TandemRepl starts one'
  end
  local text = table.concat(lines or {}, '\n') .. '\n'
  if vim.fn.chansend(vim.b[repl_buf].terminal_job_id, text) == 0 then
    return false, 'tandem: the REPL is not accepting input'
  end
  return true
end

function M.repl_stop()
  local repl_buf = live_repl()
  if not repl_buf then
    return false, 'tandem: no REPL is running'
  end
  local job = repl_session.job
  repl_session.buf = nil
  repl_session.job = nil
  pcall(vim.fn.jobstop, job)
  if vim.api.nvim_buf_is_valid(repl_buf) then
    pcall(vim.api.nvim_buf_delete, repl_buf, { force = true })
  end
  return true
end

local function diagnostic_command(kind, buf, args)
  local file, err = saved_buffer_file(buf)
  if not file then
    return nil, err
  end
  local compiler, compiler_err = compiler_or_error()
  if not compiler then
    return nil, compiler_err
  end
  local command = { compiler, kind }
  for _, arg in ipairs(args or {}) do
    command[#command + 1] = arg
  end
  command[#command + 1] = file
  return command
end

function M.check_command(buf, args)
  return diagnostic_command('check', buf, args)
end

function M.lint_command(buf, args)
  return diagnostic_command('lint', buf, args)
end

local function quickfix_item(line)
  local file, lnum, col, text = line:match('^(.-):(%d+):(%d+): (.*)$')
  if file then
    local kind = 'E'
    local warning = text:match('^warning: (.*)$')
    if warning then
      kind = 'W'
      text = warning
    end
    return { filename = file, lnum = tonumber(lnum), col = tonumber(col), text = text, type = kind }
  end
  return { text = line }
end

local function start_job(command, cwd, title, notify_exit)
  local items = {}
  local partial = { stdout = '', stderr = '' }
  local function publish()
    vim.fn.setqflist({}, ' ', { title = title, items = items })
  end
  local function add(lines)
    local changed = false
    for _, line in ipairs(lines or {}) do
      if line ~= '' then
        items[#items + 1] = quickfix_item(line)
        changed = true
      end
    end
    if changed then
      publish()
    end
  end
  local function on_data(key, data)
    if not data or #data == 0 then
      return
    end
    data[1] = partial[key] .. data[1]
    partial[key] = table.remove(data)
    add(data)
  end
  local job = vim.fn.jobstart(command, {
    cwd = cwd,
    on_stdout = function(_, data)
      on_data('stdout', data)
    end,
    on_stderr = function(_, data)
      on_data('stderr', data)
    end,
    on_exit = function(_, code)
      for _, key in ipairs({ 'stdout', 'stderr' }) do
        if partial[key] ~= '' then
          add({ partial[key] })
          partial[key] = ''
        end
      end
      publish()
      if code ~= 0 and notify_exit ~= false then
        vim.notify(title .. ' exited ' .. code, vim.log.levels.ERROR)
      end
    end,
  })
  if job <= 0 then
    return false, 'tandem: could not start ' .. command[1]
  end
  return job
end

function M.run(buf, args)
  local command, err = M.run_command(buf, args)
  if not command then
    return false, err
  end
  return start_job(command, vim.fs.dirname(command[3]), 'TandemRun')
end

function M.test(buf, args)
  local command, cwd = M.test_command(buf, args)
  if not command then
    return false, cwd
  end
  return start_job(command, cwd, 'TandemTest')
end

function M.build(buf, args)
  local command, err = M.build_command(buf, args)
  if not command then
    return false, err
  end
  return start_job(command, vim.fs.dirname(command[#command]), 'TandemBuild')
end

function M.check(buf, args)
  local command, err = M.check_command(buf, args)
  if not command then
    return false, err
  end
  return start_job(command, vim.fs.dirname(command[#command]), 'TandemCheck', false)
end

function M.lint(buf, args)
  local command, err = M.lint_command(buf, args)
  if not command then
    return false, err
  end
  return start_job(command, vim.fs.dirname(command[#command]), 'TandemLint', false)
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

  if M.config.textobjects then
    require('tandem.textobjects').map(buf)
  else
    require('tandem.textobjects').unmap(buf)
  end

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
