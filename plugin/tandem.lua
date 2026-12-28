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
vim.api.nvim_create_user_command('TandemFormat', function(opts)
  if opts.range and opts.range > 0 then
    tandem.format_buffer(0, opts.line1, opts.line2)
  else
    tandem.format_buffer(0)
  end
end, { desc = 'Format the buffer or range with tandem fmt', range = true })

vim.api.nvim_create_user_command('TandemInfo', function()
  print(tandem.info_string(0))
end, { desc = 'Report the Tandem features active in this buffer' })

local function create_job_command(name, fn, desc)
  vim.api.nvim_create_user_command(name, function(opts)
    local job, err = fn(0, opts.fargs)
    if not job then
      vim.notify(err, vim.log.levels.ERROR)
      return
    end
    vim.cmd('copen')
  end, { nargs = '*', desc = desc })
end

create_job_command('TandemRun', tandem.run, 'Run the current Tandem file with tandem run')
create_job_command('TandemBuild', tandem.build, 'Compile the current Tandem file with tandem build')
create_job_command('TandemTest', tandem.test, 'Run the Tandem test suite with tandem test')
create_job_command('TandemCheck', tandem.check, 'Typecheck the current Tandem file with tandem check')
create_job_command('TandemLint', tandem.lint, 'Lint the current Tandem file with tandem lint')

local function create_output_command(name, fn, desc)
  vim.api.nvim_create_user_command(name, function(opts)
    local buf, err = fn(0, opts.fargs)
    if not buf then
      vim.notify(err, vim.log.levels.ERROR)
    end
  end, { nargs = '*', desc = desc })
end

create_output_command('TandemIr', tandem.ir, 'Print the LLVM IR for the current Tandem file')
create_output_command('TandemAsm', tandem.asm, 'Print the assembly for the current Tandem file')

vim.api.nvim_create_user_command('TandemPkg', function(opts)
  local out, err = tandem.pkg(0, opts.fargs)
  if not out then
    vim.notify(err, vim.log.levels.ERROR)
    if #vim.fn.getqflist() > 0 then
      vim.cmd('copen')
    end
  end
end, { nargs = '*', desc = 'Show the package load order for the current Tandem file' })

vim.api.nvim_create_user_command('TandemRepl', function()
  local buf, err = tandem.repl_start(0)
  if not buf then
    vim.notify(err, vim.log.levels.ERROR)
  end
end, { desc = 'Open a Tandem REPL in a terminal split' })

vim.api.nvim_create_user_command('TandemReplSend', function(opts)
  local lines = vim.api.nvim_buf_get_lines(0, opts.line1 - 1, opts.line2, false)
  local ok, err = tandem.repl_send(lines)
  if not ok then
    vim.notify(err, vim.log.levels.ERROR)
  end
end, { range = true, desc = 'Send the current line or range to the Tandem REPL' })

vim.api.nvim_create_user_command('TandemReplStop', function()
  local ok, err = tandem.repl_stop()
  if not ok then
    vim.notify(err, vim.log.levels.ERROR)
  end
end, { desc = 'Stop the Tandem REPL' })

local function create_lsp_command(name, fn, desc)
  vim.api.nvim_create_user_command(name, function()
    local id, err = fn(0)
    if not id then
      vim.notify(err, vim.log.levels.ERROR)
    end
  end, { desc = desc })
end

create_lsp_command('TandemLspStart', tandem.start_lsp, 'Start tdm-lsp for the current Tandem buffer')
create_lsp_command('TandemLspRestart', tandem.restart_lsp, 'Restart tdm-lsp for the current Tandem buffer')

vim.api.nvim_create_user_command('TandemLspStop', function()
  tandem.stop_lsp(0)
end, { desc = 'Stop tdm-lsp for the current Tandem buffer' })
