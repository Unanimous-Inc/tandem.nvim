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

h.describe('tandem pkg', function()
  h.it('finds the package root for a buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        helpers.write(dir .. '/package.tdm', {
          'name = "geometry"',
          'entry = "src/main.tdm"',
          'deps = []',
        })
        local path = helpers.write(dir .. '/src/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        h.equal(tandem.package_root(buf), dir)
      end)
    end)
  end)

  h.it('falls back to the buffer directory without a package.tdm', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local path = helpers.write(dir .. '/src/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        h.equal(tandem.package_root(buf), dir .. '/src')
      end)
    end)
  end)

  h.it('builds a tandem pkg command for the package directory', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        helpers.write(dir .. '/package.tdm', {
          'name = "geometry"',
          'entry = "src/main.tdm"',
          'deps = []',
        })
        local path = helpers.write(dir .. '/src/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        h.equal(tandem.pkg_command(buf), { compiler, 'pkg', dir })
      end)
    end)
  end)

  h.it('reports a missing compiler before running pkg', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = dir .. '/missing-tandem'
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local ok, err = tandem.pkg(buf)
        h.equal(ok, false)
        h.contains(err, 'compiler')
        h.contains(err, 'not executable')
      end)
    end)
  end)

  h.it('shows the load order in a scratch buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "geometry\\t%s/src/main.tdm\\n" "'
            .. dir
            .. '"\nprintf "widget\\t%s/src/widget.tdm\\n" "'
            .. dir
            .. '"\nexit 0\n'
        )
        tandem.config.compiler = compiler
        helpers.write(dir .. '/package.tdm', {
          'name = "geometry"',
          'entry = "src/main.tdm"',
          'deps = []',
        })
        local path = helpers.write(dir .. '/src/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local out = tandem.pkg(buf)
        h.ok(type(out) == 'number' and vim.api.nvim_buf_is_valid(out), 'expected an output buffer, got ' .. vim.inspect(out))
        h.equal(vim.bo[out].buftype, 'nofile')
        h.equal(vim.bo[out].filetype, 'tandem-pkg')
        h.equal(vim.api.nvim_buf_get_lines(out, 0, -1, false), {
          'geometry\t' .. dir .. '/src/main.tdm',
          'widget\t' .. dir .. '/src/widget.tdm',
        })
        h.contains(vim.api.nvim_buf_get_name(out), dir)
        pcall(vim.api.nvim_buf_delete, out, { force = true })
      end)
    end)
  end)

  h.it('reports package errors into the quickfix list', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "%s/package.tdm:3: cannot find package \\"/x\\"\\n" "' .. dir .. '" >&2\nexit 1\n'
        )
        tandem.config.compiler = compiler
        helpers.write(dir .. '/package.tdm', {
          'name = "geometry"',
          'entry = "src/main.tdm"',
          'deps = ["./missing"]',
        })
        local path = helpers.write(dir .. '/src/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        vim.fn.setqflist({}, 'r')
        local ok, err = tandem.pkg(buf)
        h.equal(ok, false)
        h.contains(err, 'tandem pkg exited 1')
        h.contains(err, 'cannot find package')
        local items = vim.fn.getqflist()
        h.equal(#items, 1, 'expected one quickfix item, got ' .. vim.inspect(items))
        h.equal(items[1].lnum, 3)
        h.contains(items[1].text, 'cannot find package')
        h.equal(items[1].type, 'E')
        h.equal(vim.fn.getqflist({ title = 1 }).title, 'TandemPkg')
        close_quickfix()
      end)
    end)
  end)

  h.it('defines :TandemPkg', function()
    h.equal(vim.fn.exists(':TandemPkg'), 2)
  end)

  h.it(':TandemPkg opens the load order buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "geometry\\t%s/src/main.tdm\\n" "' .. dir .. '"\nexit 0\n'
        )
        tandem.config.compiler = compiler
        helpers.write(dir .. '/package.tdm', { 'name = "geometry"', 'entry = "src/main.tdm"', 'deps = []' })
        local path = helpers.write(dir .. '/src/app.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        vim.cmd('TandemPkg')
        local out = vim.api.nvim_get_current_buf()
        h.equal(vim.bo[out].buftype, 'nofile')
        h.equal(vim.bo[out].filetype, 'tandem-pkg')
        h.equal(vim.api.nvim_buf_get_lines(out, 0, -1, false), {
          'geometry\t' .. dir .. '/src/main.tdm',
        })
        pcall(vim.api.nvim_buf_delete, out, { force = true })
      end)
    end)
  end)

  h.it(':TandemPkg opens quickfix on package errors', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "%s/package.tdm:2: entry \'src/main.tdm\' does not exist\\n" "' .. dir .. '" >&2\nexit 1\n'
        )
        tandem.config.compiler = compiler
        helpers.write(dir .. '/package.tdm', { 'name = "geometry"', 'entry = "src/missing.tdm"', 'deps = []' })
        local path = helpers.write(dir .. '/src/app.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        vim.fn.setqflist({}, 'r')
        local messages = {}
        local original = vim.notify
        vim.notify = function(msg, level)
          messages[#messages + 1] = { msg = msg, level = level }
        end
        local ok, raised = pcall(vim.cmd, 'TandemPkg')
        vim.notify = original
        h.ok(ok, 'TandemPkg raised: ' .. tostring(raised))
        h.equal(#messages, 1, 'expected one error notification, got ' .. vim.inspect(messages))
        h.contains(messages[1].msg, 'tandem pkg exited 1')
        h.equal(messages[1].level, vim.log.levels.ERROR)
        h.equal(vim.fn.getqflist({ title = 1 }).title, 'TandemPkg')
        h.equal(#vim.fn.getqflist(), 1)
        h.ok(vim.fn.getqflist({ winid = 1 }).winid ~= 0, 'expected the quickfix window to open')
        close_quickfix()
      end)
    end)
  end)

  h.it('passes pkg arguments before the package directory', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local log = dir .. '/args.log'
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "%s\\n" "$@" > "' .. log .. '"\nprintf "geometry\\t%s/src/main.tdm\\n" "' .. dir .. '"\nexit 0\n'
        )
        tandem.config.compiler = compiler
        helpers.write(dir .. '/package.tdm', { 'name = "geometry"', 'entry = "src/main.tdm"', 'deps = []' })
        local path = helpers.write(dir .. '/src/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local out = tandem.pkg(buf, { '--quiet' })
        h.ok(type(out) == 'number', 'expected an output buffer, got ' .. vim.inspect(out))
        h.equal(vim.fn.readfile(log), { 'pkg', '--quiet', dir })
        pcall(vim.api.nvim_buf_delete, out, { force = true })
      end)
    end)
  end)

  h.it('reports a package error without a line number', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "%s/package.tdm: entry \'src/main.tdm\' does not exist\\n" "' .. dir .. '" >&2\nexit 1\n'
        )
        tandem.config.compiler = compiler
        helpers.write(dir .. '/package.tdm', { 'name = "geometry"', 'entry = "src/main.tdm"', 'deps = []' })
        local path = helpers.write(dir .. '/src/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        vim.fn.setqflist({}, 'r')
        local ok, err = tandem.pkg(buf)
        h.equal(ok, false)
        h.contains(err, 'does not exist')
        local items = vim.fn.getqflist()
        h.equal(#items, 1, 'expected one quickfix item, got ' .. vim.inspect(items))
        h.equal(items[1].lnum, 0)
        h.contains(items[1].text, 'does not exist')
        h.equal(items[1].type, 'E')
        close_quickfix()
      end)
    end)
  end)

  h.it('returns nil from package_root for an unnamed buffer', function()
    with_config(function()
      local tandem = require('tandem')
      local buf = vim.api.nvim_create_buf(true, false)
      h.equal(tandem.package_root(buf), nil)
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end)
  end)
end)

h.run()
