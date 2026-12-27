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

local function fake_compiler(dir, body)
  return helpers.executable(dir .. '/tandem', body)
end

local function close_quickfix()
  pcall(vim.cmd, 'cclose')
end

h.describe('tandem check and lint', function()
  h.it('builds a tandem check command for the current file and its arguments', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        h.equal(tandem.check_command(buf), { compiler, 'check', path })
        h.equal(tandem.check_command(buf, { '--strict' }), { compiler, 'check', '--strict', path })
      end)
    end)
  end)

  h.it('builds a tandem lint command for the current file and its arguments', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        h.equal(tandem.lint_command(buf), { compiler, 'lint', path })
        h.equal(tandem.lint_command(buf, { '--deny' }), { compiler, 'lint', '--deny', path })
      end)
    end)
  end)

  h.it('refuses to check an unsaved buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        helpers.set_lines(buf, { 'fn main(): void { return; }' })
        local ok, err = tandem.check(buf)
        h.equal(ok, false)
        h.contains(err, 'save')
      end)
    end)
  end)

  h.it('reports a missing compiler before starting a check', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = dir .. '/missing-tandem'
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local ok, err = tandem.check(buf)
        h.equal(ok, false)
        h.contains(err, 'compiler')
        h.contains(err, 'not executable')
      end)
    end)
  end)
end)

h.run()
