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

h.describe('tandem ir and asm', function()
  h.it('builds a tandem ir command for the current file and its arguments', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        h.equal(tandem.ir_command(buf), { compiler, 'ir', path })
        h.equal(
          tandem.ir_command(buf, { '-O2' }),
          { compiler, 'ir', '-O2', path }
        )
      end)
    end)
  end)

  h.it('builds a tandem asm command for the current file and its arguments', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        h.equal(tandem.asm_command(buf), { compiler, 'asm', path })
        h.equal(
          tandem.asm_command(buf, { '-O1' }),
          { compiler, 'asm', '-O1', path }
        )
      end)
    end)
  end)

  h.it('refuses to print ir for an unsaved buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        helpers.set_lines(buf, { 'fn main(): void { return; }' })
        local ok, err = tandem.ir(buf)
        h.equal(ok, false)
        h.contains(err, 'save')
      end)
    end)
  end)

  h.it('reports a missing compiler before printing asm', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = dir .. '/missing-tandem'
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local ok, err = tandem.asm(buf)
        h.equal(ok, false)
        h.contains(err, 'compiler')
        h.contains(err, 'not executable')
      end)
    end)
  end)

  h.it('opens ir output in a scratch buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "define i32 @main() {\\n"\nprintf "  ret i32 0\\n"\nprintf "}\\n"\nexit 0\n'
        )
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local out = tandem.ir(buf)
        h.ok(type(out) == 'number' and vim.api.nvim_buf_is_valid(out), 'expected an output buffer, got ' .. vim.inspect(out))
        h.equal(vim.bo[out].buftype, 'nofile')
        h.equal(vim.bo[out].modifiable, false)
        h.equal(vim.bo[out].filetype, 'tandem-ir')
        h.equal(vim.api.nvim_buf_get_lines(out, 0, -1, false), {
          'define i32 @main() {',
          '  ret i32 0',
          '}',
        })
        h.contains(vim.api.nvim_buf_get_name(out), 'app.tdm')
        pcall(vim.api.nvim_buf_delete, out, { force = true })
      end)
    end)
  end)

  h.it('opens asm output in a scratch buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf ".globl main\\n"\nprintf "main:\\n"\nprintf "  ret\\n"\nexit 0\n'
        )
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local out = tandem.asm(buf)
        h.ok(type(out) == 'number' and vim.api.nvim_buf_is_valid(out), 'expected an output buffer, got ' .. vim.inspect(out))
        h.equal(vim.bo[out].buftype, 'nofile')
        h.equal(vim.bo[out].modifiable, false)
        h.equal(vim.bo[out].filetype, 'tandem-asm')
        h.equal(vim.api.nvim_buf_get_lines(out, 0, -1, false), {
          '.globl main',
          'main:',
          '  ret',
        })
        h.contains(vim.api.nvim_buf_get_name(out), 'app.tdm')
        pcall(vim.api.nvim_buf_delete, out, { force = true })
      end)
    end)
  end)

  h.it('reports a non-zero ir exit with the compiler output', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nprintf "error: bad ir\\n" >&2\nexit 1\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local ok, err = tandem.ir(buf)
        h.equal(ok, false)
        h.contains(err, 'tandem: ir exited 1')
        h.contains(err, 'error: bad ir')
      end)
    end)
  end)

  h.it('defines :TandemIr and :TandemAsm', function()
    h.equal(vim.fn.exists(':TandemIr'), 2)
    h.equal(vim.fn.exists(':TandemAsm'), 2)
  end)

  h.it(':TandemIr runs the current file and opens the output buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nprintf "ir line\\n"\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        vim.cmd('TandemIr')
        local out = vim.api.nvim_get_current_buf()
        h.equal(vim.bo[out].buftype, 'nofile')
        h.equal(vim.bo[out].filetype, 'tandem-ir')
        h.equal(vim.api.nvim_buf_get_lines(out, 0, -1, false), { 'ir line' })
        pcall(vim.api.nvim_buf_delete, out, { force = true })
      end)
    end)
  end)

  h.it(':TandemAsm runs the current file and opens the output buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nprintf "asm line\\n"\nexit 0\n')
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        vim.cmd('TandemAsm')
        local out = vim.api.nvim_get_current_buf()
        h.equal(vim.bo[out].buftype, 'nofile')
        h.equal(vim.bo[out].filetype, 'tandem-asm')
        h.equal(vim.api.nvim_buf_get_lines(out, 0, -1, false), { 'asm line' })
        pcall(vim.api.nvim_buf_delete, out, { force = true })
      end)
    end)
  end)

  h.it('passes ir and asm arguments before the file', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local log = dir .. '/args.log'
        local compiler = fake_compiler(
          dir,
          '#!/bin/sh\nprintf "%s\\n" "$@" > "' .. log .. '"\nprintf "ok\\n"\nexit 0\n'
        )
        tandem.config.compiler = compiler
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local ir_out = tandem.ir(buf, { '-O2' })
        h.ok(type(ir_out) == 'number', 'expected an ir output buffer, got ' .. vim.inspect(ir_out))
        h.equal(vim.fn.readfile(log), { 'ir', '-O2', path })
        pcall(vim.api.nvim_buf_delete, ir_out, { force = true })
        local asm_out = tandem.asm(buf, { '-O1' })
        h.ok(type(asm_out) == 'number', 'expected an asm output buffer, got ' .. vim.inspect(asm_out))
        h.equal(vim.fn.readfile(log), { 'asm', '-O1', path })
        pcall(vim.api.nvim_buf_delete, asm_out, { force = true })
      end)
    end)
  end)

  h.it('refuses to print asm for an unnamed buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_compiler(dir, '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        local buf = vim.api.nvim_create_buf(true, false)
        local ok, err = tandem.asm(buf)
        h.equal(ok, false)
        h.contains(err, 'save')
      end)
    end)
  end)
end)

h.run()
