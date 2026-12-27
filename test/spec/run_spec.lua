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

h.describe('tandem run and test', function()
  h.it('builds a tandem run command for the current file and its arguments', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        h.equal(tandem.run_command(buf), { compiler, 'run', path })
        h.equal(tandem.run_command(buf, { 'a', 'b' }), { compiler, 'run', path, '--', 'a', 'b' })
      end)
    end)
  end)

  h.it('builds a tandem test command in the project root', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        vim.fn.mkdir(dir .. '/.git', 'p')
        local path = helpers.write(dir .. '/tests/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local command, cwd = tandem.test_command(buf, { '--watch' })
        h.equal(command, { compiler, 'test', '--watch' })
        h.equal(cwd, dir)
      end)
    end)
  end)

  h.it('refuses to run an unsaved buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        helpers.set_lines(buf, { 'fn main(): void { return; }' })
        local ok, err = tandem.run(buf)
        h.equal(ok, false)
        h.contains(err, 'save')
      end)
    end)
  end)

  h.it('reports a missing compiler before starting a run', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = dir .. '/missing-tandem'
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local ok, err = tandem.run(buf)
        h.equal(ok, false)
        h.contains(err, 'compiler')
        h.contains(err, 'not executable')
      end)
    end)
  end)

  h.it('streams run output into the quickfix list', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "hello from run\\n"\nprintf "app.tdm:2:3: something\\n" >&2\nexit 0\n'
        )
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local job = tandem.run(buf)
        h.ok(type(job) == 'number' and job > 0, 'expected a job id, got ' .. vim.inspect(job))
        vim.fn.jobwait({ job }, 5000)
        local ready = helpers.wait_for(function()
          return #vim.fn.getqflist() >= 2
        end, 5000)
        h.ok(ready, 'expected quickfix entries, got ' .. vim.inspect(vim.fn.getqflist()))
        local items = vim.fn.getqflist()
        local texts = {}
        for _, item in ipairs(items) do
          texts[#texts + 1] = item.text
        end
        h.ok(vim.tbl_contains(texts, 'hello from run'), 'expected stdout in quickfix')
        local parsed = false
        for _, item in ipairs(items) do
          if item.lnum == 2 and item.col == 3 and item.text == 'something' then
            parsed = true
          end
        end
        h.ok(parsed, 'expected app.tdm:2:3 to be parsed into a quickfix entry')
        close_quickfix()
      end)
    end)
  end)

  h.it('streams test output into the quickfix list from the project root', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "cwd=%s\\n" "$PWD"\nprintf "tests/app.tdm:4:1: failed\\n"\nexit 0\n'
        )
        tandem.config.compiler = compiler
        vim.fn.mkdir(dir .. '/.git', 'p')
        local path = helpers.write(dir .. '/tests/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local job = tandem.test(buf)
        h.ok(type(job) == 'number' and job > 0, 'expected a job id, got ' .. vim.inspect(job))
        vim.fn.jobwait({ job }, 5000)
        local ready = helpers.wait_for(function()
          return #vim.fn.getqflist() >= 2
        end, 5000)
        h.ok(ready, 'expected quickfix entries, got ' .. vim.inspect(vim.fn.getqflist()))
        local qf = vim.fn.getqflist({ title = 1 })
        h.equal(qf.title, 'TandemTest')
        local items = vim.fn.getqflist()
        local texts = {}
        for _, item in ipairs(items) do
          texts[#texts + 1] = item.text
        end
        h.ok(vim.tbl_contains(texts, 'cwd=' .. dir), 'expected the test command to run in the project root')
        local parsed = false
        for _, item in ipairs(items) do
          if item.lnum == 4 and item.col == 1 and item.text == 'failed' then
            parsed = true
          end
        end
        h.ok(parsed, 'expected tests/app.tdm:4:1 to be parsed into a quickfix entry')
        close_quickfix()
      end)
    end)
  end)

  h.it('defines :TandemRun and :TandemTest', function()
    h.equal(vim.fn.exists(':TandemRun'), 2)
    h.equal(vim.fn.exists(':TandemTest'), 2)
  end)

  h.it(':TandemRun runs the current file and opens the quickfix list', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nprintf "ran\\n"\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        vim.fn.setqflist({}, 'r')
        vim.cmd('TandemRun')
        local ready = helpers.wait_for(function()
          return vim.fn.getqflist({ title = 1 }).title == 'TandemRun' and #vim.fn.getqflist() >= 1
        end, 5000)
        h.ok(ready, 'expected quickfix output, got ' .. vim.inspect(vim.fn.getqflist()))
        h.equal(vim.fn.getqflist({ title = 1 }).title, 'TandemRun')
        h.ok(vim.fn.getqflist({ winid = 1 }).winid ~= 0, 'expected the quickfix window to open')
        close_quickfix()
      end)
    end)
  end)
end)

h.run()
