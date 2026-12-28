-- :checkhealth tandem
--
-- One line per requirement, and every failing line names the fix. This is the
-- answer to "it does not work": open this, read the red line, run what it says.

local compat = require('tandem.compat')

local M = {}

local function report(ok, detail, fix)
  local line = '- ' .. detail
  if ok then
    compat.health_ok(line)
  else
    compat.health_error(line)
  end
  if not ok and fix then
    compat.health_info('  fix: ' .. fix)
  end
end

local function needs_node(command)
  if command[1] == 'node' then
    return true
  end
  if command[1] == 'tdm-lsp' then
    local path = vim.fn.exepath('tdm-lsp')
    if path == '' then
      return false
    end
    local first = vim.fn.readfile(path, '', 1)[1]
    return first ~= nil and first:find('node', 1, true) ~= nil
  end
  return false
end

local function parser_status()
  local loaded, err = pcall(vim.treesitter.language.add, 'tandem')
  local files = vim.fn.globpath(vim.o.runtimepath, 'parser/tandem.*', true, true)
  local file = files ~= nil and files[1] or nil
  return loaded, file, err
end

function M.check()
  local tandem = require('tandem')

  compat.health_start('tandem: Neovim integration')

  -- 1. filetype
  local filetype_ok = vim.fn.globpath(vim.o.runtimepath, 'ftdetect/tdm.lua', true, true) ~= nil
    and #vim.fn.globpath(vim.o.runtimepath, 'ftdetect/tdm.lua', true, true) > 0
  report(
    filetype_ok,
    filetype_ok and 'ftdetect/tdm.lua found: .tdm files get filetype tdm'
      or 'ftdetect/tdm.lua not found: .tdm files will not get a filetype',
    'the plugin is not on the runtimepath; run scripts/install.fish'
  )

  -- 2. parser
  local parser_ok, parser_file, parser_err = parser_status()
  if parser_ok and parser_file then
    report(true, 'parser found: ' .. parser_file)
  elseif parser_file then
    report(
      false,
      'parser found but failed to load: ' .. tostring(parser_err),
      'rebuild the parser with scripts/install.fish; it may be built for another Neovim ABI'
    )
  else
    report(
      false,
      'parser/tandem.so not found: no highlighting, folding or indent queries',
      'run scripts/install.fish (it builds the parser with cc), or copy parser/tandem.so into '
        .. vim.fn.stdpath('data')
        .. '/site/parser/'
    )
  end

  -- 3. queries
  for _, name in ipairs({ 'highlights', 'folds', 'injections', 'textobjects' }) do
    local ok, query = pcall(vim.treesitter.query.get, 'tandem', name)
    -- The first three are copies of tandem-treesitter's; textobjects.scm is
    -- the plugin's own, so its fix is a reinstall rather than a re-sync.
    local fix
    if name == 'textobjects' then
      fix = 'the query lives in queries/tandem/' .. name .. '.scm; reinstall the plugin to restore it'
    else
      fix = 'the queries live in queries/tandem/' .. name .. '.scm; run scripts/sync-queries.fish '
        .. 'to copy them from the grammar repository'
    end
    report(
      ok and query ~= nil,
      ok and query and ('query ' .. name .. ' loaded')
        or ('query ' .. name .. ' missing or invalid: ' .. tostring(query)),
      fix
    )
  end

  -- 4. the compiler and its formatter
  local formatter = tandem.formatter_command()
  local formatter_ok = vim.fn.executable(formatter[1]) == 1
  report(
    formatter_ok,
    formatter_ok and ('formatter: ' .. table.concat(formatter, ' ') .. ' (' .. tandem.formatter_source() .. ')')
      or ('formatter not executable: ' .. table.concat(formatter, ' ')),
    'put tdm-fmt on $PATH, set $TANDEM_FMT, or set setup({ formatter = ... })'
  )

  -- 5. the language server
  local lsp = tandem.lsp_command()
  if not tandem.config.lsp then
    compat.health_info('- tdm-lsp: disabled by configuration (lsp = false)')
  elseif not lsp then
    report(
      false,
      'tdm-lsp not found: no diagnostics, no formatting from the server',
      'put tdm-lsp on $PATH (scripts/install.fish links it into ~/.local/bin) or set lsp_command'
    )
  elseif needs_node(lsp) and vim.fn.executable('node') ~= 1 then
    report(
      false,
      'tdm-lsp needs node: node is not executable',
      'install node or set lsp_command to a server that runs without it'
    )
  else
    local client_ok = #compat.lsp_clients({ name = 'tdm-lsp' }) > 0
    report(
      true,
      'tdm-lsp: ' .. table.concat(lsp, ' ') .. (client_ok and ' (running)' or ' (not started yet)')
    )
  end

  -- 6. the compiler itself
  local bin = tandem.compiler_path()
  if not bin then
    report(
      false,
      'tandem compiler not found: formatting and diagnostics cannot run',
      'set $TANDEM_BIN, put tandem on $PATH, or set setup({ compiler = ... })'
    )
  elseif vim.fn.executable(bin) ~= 1 then
    report(
      false,
      'tandem compiler not executable: ' .. bin,
      'set $TANDEM_BIN or setup({ compiler = ... }) to an executable tandem binary'
    )
  else
    local version = vim.fn.system({ bin, '--version' })
    if vim.v.shell_error ~= 0 then
      report(
        false,
        'tandem --version failed: ' .. vim.trim(version or ''),
        'check that ' .. bin .. ' is a working tandem compiler'
      )
    else
      compat.health_info('- tandem: ' .. vim.trim(version or 'unknown') .. ' (' .. bin .. ')')
    end
  end
end

return M
