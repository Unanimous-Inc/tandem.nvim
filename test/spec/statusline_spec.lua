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

local function with_compat(name, impl, fn)
  local compat = require('tandem.compat')
  local original = compat[name]
  compat[name] = impl
  local ok, err = xpcall(fn, debug.traceback)
  compat[name] = original
  if not ok then
    error(err, 0)
  end
end

local function fake_tools(dir)
  local compiler = helpers.executable(dir .. '/tandem', '#!/bin/sh\nexit 0\n')
  local formatter = helpers.executable(dir .. '/tdm-fmt', '#!/bin/sh\ncat\n')
  return compiler, formatter
end

h.describe('tandem.statusline', function()
  h.it('returns an empty string for a non-Tandem buffer', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/notes.txt', { 'not tandem' })
      helpers.open(path)
      h.equal(require('tandem').statusline(), '')
    end)
  end)

  h.it('reports tdm and fmt for a Tandem buffer with an executable formatter', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler, formatter = fake_tools(dir)
        tandem.config.lsp = false
        tandem.config.compiler = compiler
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        h.equal(tandem.statusline(), 'tdm fmt')
      end)
    end)
  end)

  h.it('reports fmt for a formatter path string from setup()', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler, formatter = fake_tools(dir)
        tandem.config.lsp = false
        tandem.config.compiler = compiler
        tandem.config.formatter = formatter
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        h.equal(tandem.statusline(), 'tdm fmt')
      end)
    end)
  end)

  h.it('reports lsp when a tdm-lsp client is attached', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler, formatter = fake_tools(dir)
        tandem.config.lsp = false
        tandem.config.compiler = compiler
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local seen
        with_compat('lsp_clients', function(filter)
          seen = filter
          return { { name = 'tdm-lsp' } }
        end, function()
          h.equal(tandem.statusline(buf), 'tdm lsp fmt')
        end)
        h.equal(seen.bufnr, buf)
        h.equal(seen.name, 'tdm-lsp')
      end)
    end)
  end)

  h.it('reports a missing parser', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler, formatter = fake_tools(dir)
        tandem.config.lsp = false
        tandem.config.compiler = compiler
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local original = vim.treesitter.get_parser
        vim.treesitter.get_parser = function()
          error('no parser')
        end
        local ok, result = pcall(tandem.statusline, buf)
        vim.treesitter.get_parser = original
        if not ok then
          error(result, 0)
        end
        h.equal(result, 'tdm fmt !parser')
      end)
    end)
  end)

  h.it('reports a missing compiler', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local _, formatter = fake_tools(dir)
        tandem.config.lsp = false
        tandem.config.compiler = dir .. '/missing-tandem'
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        h.equal(tandem.statusline(buf), 'tdm fmt !compiler')
      end)
    end)
  end)

  h.it('returns an empty string for an invalid buffer', function()
    h.equal(require('tandem').statusline(999999), '')
  end)

  h.it('orders the statusline segments consistently', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local _, formatter = fake_tools(dir)
        tandem.config.lsp = false
        tandem.config.compiler = dir .. '/missing-tandem'
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        local original = vim.treesitter.get_parser
        vim.treesitter.get_parser = function()
          error('no parser')
        end
        local result
        local ok, err = pcall(function()
          with_compat('lsp_clients', function()
            return { { name = 'tdm-lsp' } }
          end, function()
            result = tandem.statusline(buf)
          end)
        end)
        vim.treesitter.get_parser = original
        if not ok then
          error(err, 0)
        end
        h.equal(result, 'tdm lsp fmt !parser !compiler')
      end)
    end)
  end)
end)

h.run()
