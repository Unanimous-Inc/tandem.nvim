local h = require('test.harness')
local helpers = require('test.helpers')

local function with_config(fn)
  local tandem = require('tandem')
  local saved = vim.deepcopy(tandem.config)
  local ok, err = xpcall(fn, debug.traceback)
  tandem.config = saved
  if not ok then
    error(err, 0)
  end
end

h.describe('tandem.setup', function()
  h.it('clears the format_on_save autocmd when disabled', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.setup({ lsp = false })
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        tandem.setup({ format_on_save = true })
        local enabled = vim.api.nvim_get_autocmds({ event = 'BufWritePre', buffer = buf })
        h.ok(#enabled > 0, 'expected a BufWritePre autocmd')
        tandem.setup({ format_on_save = false })
        local disabled = vim.api.nvim_get_autocmds({ event = 'BufWritePre', buffer = buf })
        h.equal(#disabled, 0, 'expected the BufWritePre autocmd to be cleared')
      end)
    end)
  end)

  h.it('formats on write when format_on_save is enabled', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(
          dir .. '/fmt',
          '#!/bin/sh\ncat >/dev/null\nprintf "const x: number = 1;\\n"\n'
        )
        tandem.setup({ lsp = false, formatter = { formatter }, format_on_save = true })
        local path = helpers.write(dir .. '/sample.tdm', { 'const   x:number=1;' })
        local buf = helpers.open(path)
        vim.cmd('write')
        h.equal(helpers.lines(buf), { 'const x: number = 1;' })
      end)
    end)
  end)

  h.it('keeps options that are not passed', function()
    with_config(function()
      local tandem = require('tandem')
      tandem.setup({ lsp = false, formatter = { 'first-fmt' } })
      tandem.setup({ formatter = { 'second-fmt' } })
      h.equal(tandem.config.lsp, false)
      h.equal(tandem.formatter_command(), { 'second-fmt' })
    end)
  end)

  h.it('deletes the format augroup when disabled', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.setup({ lsp = false })
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        tandem.setup({ format_on_save = true })
        h.ok(pcall(vim.api.nvim_get_autocmds, { group = 'tandem_format_' .. buf }), 'expected the group to exist')
        tandem.setup({ format_on_save = false })
        h.ok(
          not pcall(vim.api.nvim_get_autocmds, { group = 'tandem_format_' .. buf }),
          'expected the format augroup to be deleted'
        )
      end)
    end)
  end)

  h.it('deletes the format augroup when the buffer is deleted', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.setup({ lsp = false })
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        tandem.setup({ format_on_save = true })
        h.ok(pcall(vim.api.nvim_get_autocmds, { group = 'tandem_format_' .. buf }), 'expected the group to exist')
        vim.api.nvim_buf_delete(buf, { force = true })
        h.ok(
          not pcall(vim.api.nvim_get_autocmds, { group = 'tandem_format_' .. buf }),
          'expected the format augroup to be deleted'
        )
      end)
    end)
  end)
end)

h.run()
