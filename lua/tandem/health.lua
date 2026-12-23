-- :checkhealth tandem
--
-- One line per requirement, and every failing line names the fix. This is the
-- answer to "it does not work": open this, read the red line, run what it says.

local M = {}

local function report(name, ok, detail, fix)
  local line = ok and ('- ' .. detail) or ('- ' .. detail)
  vim.health[name and 'ok' or 'error'](line)
  if not ok and fix then
    vim.health.info('  fix: ' .. fix)
  end
end

function M.check()
  local tandem = require('tandem')

  vim.health.start('tandem: Neovim integration')

  -- 1. filetype
  local filetype_ok = vim.fn.globpath(vim.o.runtimepath, 'ftdetect/tdm.lua', true, true) ~= nil
    and #vim.fn.globpath(vim.o.runtimepath, 'ftdetect/tdm.lua', true, true) > 0
  report(
    filetype_ok,
    filetype_ok,
    filetype_ok and 'ftdetect/tdm.lua found: .tdm files get filetype tdm'
      or 'ftdetect/tdm.lua not found: .tdm files will not get a filetype',
    'the plugin is not on the runtimepath; run scripts/install.fish'
  )

  -- 2. parser
  local parser_ok, parser_path = pcall(vim.treesitter.language.add, 'tandem')
  local parser_file = vim.fn.globpath(vim.o.runtimepath, 'parser/tandem.*', true, true)
  parser_ok = parser_ok and parser_file ~= nil and #parser_file > 0
  report(
    parser_ok,
    parser_ok,
    parser_ok and ('parser found: ' .. parser_file[1])
      or 'parser/tandem.so not found: no highlighting, folding or indent queries',
    'run scripts/install.fish (it builds the parser with cc), or copy parser/tandem.so into '
      .. vim.fn.stdpath('data')
      .. '/site/parser/'
  )

  -- 3. queries
  for _, name in ipairs({ 'highlights', 'folds' }) do
    local ok, query = pcall(vim.treesitter.query.get, 'tandem', name)
    report(
      ok,
      ok and query ~= nil,
      ok and query and ('query ' .. name .. ' loaded')
        or ('query ' .. name .. ' missing or invalid: ' .. tostring(query)),
      'the queries live in queries/tandem/' .. name .. '.scm; run scripts/sync-queries.fish '
        .. 'to copy them from the grammar repository'
    )
  end

  -- 4. the compiler and its formatter
  local formatter = tandem.formatter_command()
  local formatter_ok = vim.fn.executable(formatter[1]) == 1
  report(
    formatter_ok,
    formatter_ok,
    formatter_ok and ('formatter: ' .. table.concat(formatter, ' ') .. ' (' .. tandem.formatter_source() .. ')')
      or ('formatter not executable: ' .. table.concat(formatter, ' ')),
    'set $TANDEM_BIN or vim.g.tandem_bin to the tandem binary, or put tdm-fmt on $PATH'
  )

  -- 5. the language server
  local lsp = tandem.lsp_command()
  if not tandem.config.lsp then
    vim.health.info('- tdm-lsp: disabled by configuration (lsp = false)')
  elseif not lsp then
    report(false, false, 'tdm-lsp not found: no diagnostics, no formatting from the server',
      'put tdm-lsp on $PATH (scripts/install.fish links it into ~/.local/bin) or set lsp_command')
  else
    local client_ok = #vim.lsp.get_clients({ name = 'tdm-lsp' }) > 0
    report(
      true,
      true,
      'tdm-lsp: ' .. table.concat(lsp, ' ') .. (client_ok and ' (running)' or ' (not started yet)')
    )
  end

  -- 6. what the compiler says about itself
  local bin = tandem.compiler_path()
  if bin then
    local version = vim.fn.system({ bin, '--version' })
    vim.health.info('- tandem: ' .. vim.trim(version or 'unknown') .. ' (' .. bin .. ')')
  end
end

return M
