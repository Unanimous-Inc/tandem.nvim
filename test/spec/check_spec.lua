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

local function quickfix_has(text)
  for _, item in ipairs(vim.fn.getqflist()) do
    if item.text == text then
      return true
    end
  end
  return false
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

  h.it('streams check errors into the quickfix list with error type', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "app.tdm:2:3: Type error: nope\\n" >&2\nexit 1\n'
        )
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local job = tandem.check(buf)
        h.ok(type(job) == 'number' and job > 0, 'expected a job id, got ' .. vim.inspect(job))
        vim.fn.jobwait({ job }, 5000)
        local ready = helpers.wait_for(function()
          return #vim.fn.getqflist() >= 1
        end, 5000)
        h.ok(ready, 'expected quickfix entries, got ' .. vim.inspect(vim.fn.getqflist()))
        local qf = vim.fn.getqflist({ title = 1 })
        h.equal(qf.title, 'TandemCheck')
        local item = vim.fn.getqflist()[1]
        h.equal(item.lnum, 2)
        h.equal(item.col, 3)
        h.equal(item.text, 'Type error: nope')
        h.equal(item.type, 'E')
        close_quickfix()
      end)
    end)
  end)

  h.it('streams lint warnings into the quickfix list with warning type', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "app.tdm:3:1: warning: unused binding [unused-binding]\\n" >&2\nexit 0\n'
        )
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local job = tandem.lint(buf)
        h.ok(type(job) == 'number' and job > 0, 'expected a job id, got ' .. vim.inspect(job))
        vim.fn.jobwait({ job }, 5000)
        local ready = helpers.wait_for(function()
          return #vim.fn.getqflist() >= 1
        end, 5000)
        h.ok(ready, 'expected quickfix entries, got ' .. vim.inspect(vim.fn.getqflist()))
        local qf = vim.fn.getqflist({ title = 1 })
        h.equal(qf.title, 'TandemLint')
        local item = vim.fn.getqflist()[1]
        h.equal(item.lnum, 3)
        h.equal(item.col, 1)
        h.equal(item.text, 'unused binding [unused-binding]')
        h.equal(item.type, 'W')
        close_quickfix()
      end)
    end)
  end)

  h.it('defines :TandemCheck and :TandemLint', function()
    h.equal(vim.fn.exists(':TandemCheck'), 2)
    h.equal(vim.fn.exists(':TandemLint'), 2)
  end)

  h.it(':TandemCheck runs the current file and opens the quickfix list', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "app.tdm:2:3: Type error: nope\\n" >&2\nexit 1\n'
        )
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        vim.fn.setqflist({}, 'r')
        vim.cmd('TandemCheck')
        local ready = helpers.wait_for(function()
          return vim.fn.getqflist({ title = 1 }).title == 'TandemCheck' and quickfix_has('Type error: nope')
        end, 5000)
        h.ok(ready, 'expected quickfix output, got ' .. vim.inspect(vim.fn.getqflist()))
        h.equal(vim.fn.getqflist({ title = 1 }).title, 'TandemCheck')
        h.ok(vim.fn.getqflist({ winid = 1 }).winid ~= 0, 'expected the quickfix window to open')
        close_quickfix()
      end)
    end)
  end)

  h.it(':TandemLint runs the current file and opens the quickfix list', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "app.tdm:3:1: warning: unused binding [unused-binding]\\n" >&2\nexit 0\n'
        )
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        vim.fn.setqflist({}, 'r')
        vim.cmd('TandemLint')
        local ready = helpers.wait_for(function()
          return vim.fn.getqflist({ title = 1 }).title == 'TandemLint'
            and quickfix_has('unused binding [unused-binding]')
        end, 5000)
        h.ok(ready, 'expected quickfix output, got ' .. vim.inspect(vim.fn.getqflist()))
        h.equal(vim.fn.getqflist({ title = 1 }).title, 'TandemLint')
        h.ok(vim.fn.getqflist({ winid = 1 }).winid ~= 0, 'expected the quickfix window to open')
        close_quickfix()
      end)
    end)
  end)

  h.it(':TandemLint passes arguments to the compiler', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nprintf "args=%s\\n" "$*"\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        vim.fn.setqflist({}, 'r')
        vim.cmd('TandemLint --deny')
        local ready = helpers.wait_for(function()
          return vim.fn.getqflist({ title = 1 }).title == 'TandemLint'
            and quickfix_has('args=lint --deny ' .. path)
        end, 5000)
        h.ok(ready, 'expected quickfix output, got ' .. vim.inspect(vim.fn.getqflist()))
        h.equal(vim.fn.getqflist()[1].text, 'args=lint --deny ' .. path)
        close_quickfix()
      end)
    end)
  end)
end)

h.run()
