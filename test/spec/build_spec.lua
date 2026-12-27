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

h.describe('tandem build', function()
  h.it('builds a tandem build command for the current file and its arguments', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        h.equal(tandem.build_command(buf), { compiler, 'build', path })
        h.equal(
          tandem.build_command(buf, { '-O2', '-o', dir .. '/app' }),
          { compiler, 'build', '-O2', '-o', dir .. '/app', path }
        )
      end)
    end)
  end)

  h.it('refuses to build an unsaved buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        helpers.set_lines(buf, { 'fn main(): void { return; }' })
        local ok, err = tandem.build(buf)
        h.equal(ok, false)
        h.contains(err, 'save')
      end)
    end)
  end)

  h.it('reports a missing compiler before starting a build', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = dir .. '/missing-tandem'
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local ok, err = tandem.build(buf)
        h.equal(ok, false)
        h.contains(err, 'compiler')
        h.contains(err, 'not executable')
      end)
    end)
  end)

  h.it('streams build output into the quickfix list', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "compiled app\\n"\nprintf "app.tdm:2:3: error: bad\\n" >&2\nexit 0\n'
        )
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local job = tandem.build(buf)
        h.ok(type(job) == 'number' and job > 0, 'expected a job id, got ' .. vim.inspect(job))
        vim.fn.jobwait({ job }, 5000)
        local ready = helpers.wait_for(function()
          return #vim.fn.getqflist() >= 2
        end, 5000)
        h.ok(ready, 'expected quickfix entries, got ' .. vim.inspect(vim.fn.getqflist()))
        h.equal(vim.fn.getqflist({ title = 1 }).title, 'TandemBuild')
        local items = vim.fn.getqflist()
        local texts = {}
        for _, item in ipairs(items) do
          texts[#texts + 1] = item.text
        end
        h.ok(vim.tbl_contains(texts, 'compiled app'), 'expected stdout in quickfix')
        local parsed = false
        for _, item in ipairs(items) do
          if item.lnum == 2 and item.col == 3 and item.text == 'error: bad' then
            parsed = true
          end
        end
        h.ok(parsed, 'expected app.tdm:2:3 to be parsed into a quickfix entry')
        close_quickfix()
      end)
    end)
  end)

  h.it('defines :TandemBuild', function()
    h.equal(vim.fn.exists(':TandemBuild'), 2)
  end)

  h.it(':TandemBuild runs the current file and opens the quickfix list', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nprintf "built\\n"\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        vim.fn.setqflist({}, 'r')
        vim.cmd('TandemBuild')
        local ready = helpers.wait_for(function()
          return vim.fn.getqflist({ title = 1 }).title == 'TandemBuild' and #vim.fn.getqflist() >= 1
        end, 5000)
        h.ok(ready, 'expected quickfix output, got ' .. vim.inspect(vim.fn.getqflist()))
        h.equal(vim.fn.getqflist({ title = 1 }).title, 'TandemBuild')
        h.ok(vim.fn.getqflist({ winid = 1 }).winid ~= 0, 'expected the quickfix window to open')
        close_quickfix()
      end)
    end)
  end)

  h.it('passes build arguments before the file', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local log = dir .. '/args.log'
        local compiler = fake_compiler(dir, '#!/bin/sh\nprintf "%s\\n" "$@" > "' .. log .. '"\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local job = tandem.build(buf, { '-O2', '-o', dir .. '/app' })
        h.ok(type(job) == 'number' and job > 0, 'expected a job id, got ' .. vim.inspect(job))
        vim.fn.jobwait({ job }, 5000)
        local lines = vim.fn.readfile(log)
        h.equal(lines, { 'build', '-O2', '-o', dir .. '/app', path })
      end)
    end)
  end)

  h.it('reports a non-zero build exit', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nprintf "error: nope\\n" >&2\nexit 1\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local messages = {}
        local original = vim.notify
        vim.notify = function(msg, level)
          messages[#messages + 1] = { msg = msg, level = level }
        end
        local ok, err = pcall(function()
          local job = tandem.build(buf)
          h.ok(type(job) == 'number' and job > 0, 'expected a job id, got ' .. vim.inspect(job))
          vim.fn.jobwait({ job }, 5000)
          local ready = helpers.wait_for(function()
            return #messages > 0
          end, 5000)
          h.ok(ready, 'expected a build failure notification')
          h.contains(messages[1].msg, 'TandemBuild exited 1')
          h.equal(messages[1].level, vim.log.levels.ERROR)
        end)
        vim.notify = original
        if not ok then
          error(err, 0)
        end
        close_quickfix()
      end)
    end)
  end)

  h.it('refuses to build an unnamed buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local buf = vim.api.nvim_create_buf(true, false)
        local ok, err = tandem.build(buf)
        h.equal(ok, false)
        h.contains(err, 'save')
      end)
    end)
  end)

  h.it('builds the requested buffer, not only the current one', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local first = helpers.write(dir .. '/first.tdm', { 'fn main(): void {}' })
        local second = helpers.write(dir .. '/second.tdm', { 'fn main(): void {}' })
        local first_buf = helpers.open(first)
        helpers.open(second)
        h.equal(tandem.build_command(first_buf), { compiler, 'build', first })
      end)
    end)
  end)
end)

h.run()
