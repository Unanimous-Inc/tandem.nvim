local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root

local function capture_health()
  local calls = {}
  local original = vim.health
  vim.health = {
    start = function(message)
      calls[#calls + 1] = { kind = 'start', message = message }
    end,
    ok = function(message)
      calls[#calls + 1] = { kind = 'ok', message = message }
    end,
    info = function(message)
      calls[#calls + 1] = { kind = 'info', message = message }
    end,
    warn = function(message)
      calls[#calls + 1] = { kind = 'warn', message = message }
    end,
    error = function(message)
      calls[#calls + 1] = { kind = 'error', message = message }
    end,
  }
  local ok, err = pcall(require('tandem.health').check)
  vim.health = original
  if not ok then
    error(err, 0)
  end
  return calls
end

local function find(calls, kind, needle)
  for _, call in ipairs(calls) do
    if call.kind == kind and call.message:find(needle, 1, true) then
      return call
    end
  end
  return nil
end

local function with_config(fn)
  local tandem = require('tandem')
  local saved = vim.deepcopy(tandem.config)
  local saved_path = vim.env.PATH
  local saved_home = vim.env.HOME
  local saved_bin = vim.env.TANDEM_BIN
  local saved_g = vim.g.tandem_bin
  local ok, err = xpcall(fn, debug.traceback)
  tandem.config = saved
  vim.env.PATH = saved_path
  vim.env.HOME = saved_home
  vim.env.TANDEM_BIN = saved_bin
  vim.g.tandem_bin = saved_g
  if not ok then
    error(err, 0)
  end
end

local function with_env(vars, fn)
  local saved = {}
  for key, value in pairs(vars) do
    saved[key] = vim.env[key]
    vim.env[key] = value
  end
  local ok, err = xpcall(fn, debug.traceback)
  for key, _ in pairs(saved) do
    vim.env[key] = saved[key]
  end
  if not ok then
    error(err, 0)
  end
end

local function with_parser_add(impl, fn)
  local original = vim.treesitter.language.add
  vim.treesitter.language.add = impl
  local ok, err = xpcall(fn, debug.traceback)
  vim.treesitter.language.add = original
  if not ok then
    error(err, 0)
  end
end

local function fake_tools(dir)
  local compiler = helpers.executable(dir .. '/tandem', '#!/bin/sh\necho "tandem 9.9.9"\n')
  local formatter = helpers.executable(dir .. '/tdm-fmt', '#!/bin/sh\ncat\n')
  return compiler, formatter
end

h.describe(':checkhealth tandem', function()
  h.it('reports every requirement as ok with the tools it found', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local compiler, formatter = fake_tools(dir)
        local tandem = require('tandem')
        tandem.config.compiler = compiler
        tandem.config.formatter = { formatter }
        tandem.config.lsp_command = { 'node', root .. '/bin/tdm-lsp.mjs' }
        local calls = capture_health()
        h.equal(calls[1].kind, 'start')
        h.equal(calls[1].message, 'tandem: Neovim integration')
        h.ok(find(calls, 'ok', 'ftdetect/tdm.lua found'), 'expected the filetype line to be ok')
        h.ok(find(calls, 'ok', 'parser found'), 'expected the parser line to be ok')
        h.ok(find(calls, 'ok', 'query highlights loaded'), 'expected the highlights line to be ok')
        h.ok(find(calls, 'ok', 'query folds loaded'), 'expected the folds line to be ok')
        h.ok(find(calls, 'ok', 'query injections loaded'), 'expected the injections line to be ok')
        h.ok(find(calls, 'ok', 'query textobjects loaded'), 'expected the textobjects line to be ok')
        h.ok(find(calls, 'ok', 'formatter: ' .. formatter), 'expected the formatter line to name the tool')
        h.ok(find(calls, 'ok', 'tdm-lsp: node'), 'expected the language server line to name the command')
        h.ok(find(calls, 'info', 'tandem 9.9.9'), 'expected the compiler version line')
        h.equal(find(calls, 'error', ''), nil, 'no line should be an error')
      end)
    end)
  end)

  h.it('accepts string formatter and lsp commands from setup()', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local compiler, formatter = fake_tools(dir)
        local tandem = require('tandem')
        tandem.config.compiler = compiler
        tandem.config.formatter = formatter
        tandem.config.lsp_command = 'node'
        local calls = capture_health()
        h.ok(find(calls, 'ok', 'formatter: ' .. formatter), 'expected the formatter line to be ok')
        h.ok(find(calls, 'ok', 'tdm-lsp: node'), 'expected the language server line to be ok')
        h.equal(find(calls, 'error', ''), nil, 'no line should be an error')
      end)
    end)
  end)

  h.it('names the fix when the formatter is not executable', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local compiler = fake_tools(dir)
        local tandem = require('tandem')
        tandem.config.compiler = compiler
        tandem.config.formatter = { dir .. '/missing-tdm-fmt' }
        tandem.config.lsp_command = { 'node', root .. '/bin/tdm-lsp.mjs' }
        local calls = capture_health()
        h.ok(find(calls, 'error', 'formatter not executable'), 'expected an error line for the formatter')
        h.ok(find(calls, 'info', 'fix: '), 'expected a fix line for the formatter')
        h.ok(find(calls, 'info', '$TANDEM_FMT'), 'expected the formatter fix to name $TANDEM_FMT')
        h.ok(
          find(calls, 'info', 'setup({ formatter'),
          'expected the formatter fix to name setup({ formatter = ... })'
        )
      end)
    end)
  end)

  h.it('says the language server is disabled when lsp = false', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local compiler, formatter = fake_tools(dir)
        local tandem = require('tandem')
        tandem.config.compiler = compiler
        tandem.config.formatter = { formatter }
        tandem.config.lsp = false
        local calls = capture_health()
        h.ok(
          find(calls, 'info', 'tdm-lsp: disabled by configuration'),
          'expected the disabled line'
        )
      end)
    end)
  end)

  h.it('reports a missing language server with the fix', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local compiler, formatter = fake_tools(dir)
        local tandem = require('tandem')
        tandem.config.compiler = compiler
        tandem.config.formatter = { formatter }
        tandem.config.lsp_command = nil
        vim.env.PATH = dir
        local calls = capture_health()
        h.ok(find(calls, 'error', 'tdm-lsp not found'), 'expected an error line for the language server')
        h.ok(find(calls, 'info', 'fix: '), 'expected a fix line for the language server')
      end)
    end)
  end)

  h.it('finds the compiler from $TANDEM_BIN, vim.g.tandem_bin and the .capy checkout', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local env_bin = helpers.executable(dir .. '/env-tandem', '#!/bin/sh\necho "tandem 1.2.3"\n')
        local saved_g = vim.g.tandem_bin
        local ok, err = xpcall(function()
          tandem.config.compiler = nil
          vim.g.tandem_bin = nil
          with_env({ TANDEM_BIN = env_bin }, function()
            h.equal(tandem.compiler_path(), env_bin)
          end)
          with_env({ TANDEM_BIN = '' }, function()
            vim.g.tandem_bin = env_bin
            h.equal(tandem.compiler_path(), env_bin)
            vim.g.tandem_bin = nil
            local home = dir .. '/home'
            local empty = dir .. '/empty'
            vim.fn.mkdir(empty, 'p')
            local capy = helpers.executable(
              home .. '/.capy/projects/tandem/tandem/bin/tandem',
              '#!/bin/sh\necho "tandem 4.5.6"\n'
            )
            with_env({ HOME = home, PATH = empty }, function()
              h.equal(tandem.compiler_path(), capy)
            end)
          end)
        end, debug.traceback)
        vim.g.tandem_bin = saved_g
        if not ok then
          error(err, 0)
        end
      end)
    end)
  end)

  h.it('reports a missing compiler with the fix', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local empty = dir .. '/empty'
        vim.fn.mkdir(empty, 'p')
        tandem.config.compiler = nil
        tandem.config.formatter = nil
        tandem.config.lsp_command = nil
        vim.g.tandem_bin = nil
        with_env({ HOME = dir, PATH = empty, TANDEM_BIN = '' }, function()
          local calls = capture_health()
          h.ok(find(calls, 'error', 'tandem compiler not found'), 'expected an error line for the missing compiler')
          h.ok(find(calls, 'info', 'fix: '), 'expected a fix line for the missing compiler')
          h.ok(find(calls, 'ok', 'formatter: ' .. root .. '/bin/tdm-fmt'), 'expected the bundled formatter to be reported')
        end)
      end)
    end)
  end)

  h.it('reports a non-executable compiler with the fix', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local bin = helpers.write(dir .. '/tandem', '#!/bin/sh\necho "tandem 1.0.0"\n')
        tandem.config.compiler = bin
        tandem.config.formatter = { 'tdm-fmt' }
        tandem.config.lsp_command = { 'node', root .. '/bin/tdm-lsp.mjs' }
        local calls = capture_health()
        h.ok(
          find(calls, 'error', 'tandem compiler not executable: ' .. bin),
          'expected an error line for the non-executable compiler'
        )
        h.ok(find(calls, 'info', 'fix: '), 'expected a fix line for the non-executable compiler')
      end)
    end)
  end)

  h.it('reports a compiler whose --version fails', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local bin = helpers.executable(dir .. '/tandem', '#!/bin/sh\necho "boom" >&2\nexit 1\n')
        tandem.config.compiler = bin
        tandem.config.formatter = { 'tdm-fmt' }
        tandem.config.lsp_command = { 'node', root .. '/bin/tdm-lsp.mjs' }
        local calls = capture_health()
        h.ok(
          find(calls, 'error', 'tandem --version failed: boom'),
          'expected an error line for the failing version command'
        )
        h.ok(find(calls, 'info', 'fix: '), 'expected a fix line for the failing version command')
      end)
    end)
  end)

  h.it('reports tdm-lsp needing node when node is not executable', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_tools(dir)
        local bin = dir .. '/bin'
        vim.fn.mkdir(bin, 'p')
        helpers.executable(bin .. '/tdm-lsp', '#!/usr/bin/env node\n')
        tandem.config.compiler = compiler
        tandem.config.formatter = { 'tdm-fmt' }
        tandem.config.lsp_command = nil
        with_env({ PATH = bin }, function()
          local calls = capture_health()
          h.ok(find(calls, 'error', 'tdm-lsp needs node'), 'expected an error line for the missing node runtime')
          h.ok(find(calls, 'info', 'fix: '), 'expected a fix line for the missing node runtime')
        end)
      end)
    end)
  end)

  h.it('accepts tdm-lsp on PATH when node is executable', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_tools(dir)
        local bin = dir .. '/bin'
        vim.fn.mkdir(bin, 'p')
        helpers.executable(bin .. '/tdm-lsp', '#!/usr/bin/env node\n')
        helpers.executable(bin .. '/node', '#!/bin/sh\nexit 0\n')
        tandem.config.compiler = compiler
        tandem.config.formatter = { 'tdm-fmt' }
        tandem.config.lsp_command = nil
        with_env({ PATH = bin }, function()
          local calls = capture_health()
          h.ok(find(calls, 'ok', 'tdm-lsp: tdm-lsp'), 'expected the language server line to be ok')
          h.equal(find(calls, 'error', 'tdm-lsp needs node'), nil, 'node is executable, so no error')
        end)
      end)
    end)
  end)

  h.it('reports a parser file that exists but fails to load', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler, formatter = fake_tools(dir)
        tandem.config.compiler = compiler
        tandem.config.formatter = { formatter }
        tandem.config.lsp_command = { 'node', root .. '/bin/tdm-lsp.mjs' }
        with_parser_add(function()
          error('ABI mismatch')
        end, function()
          local calls = capture_health()
          h.ok(find(calls, 'error', 'parser found but failed to load'), 'expected a load-failure line')
          h.ok(find(calls, 'error', 'ABI mismatch'), 'expected the load error to be named')
        end)
      end)
    end)
  end)

  h.it('names the parser fix when the parser file fails to load', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler, formatter = fake_tools(dir)
        tandem.config.compiler = compiler
        tandem.config.formatter = { formatter }
        tandem.config.lsp_command = { 'node', root .. '/bin/tdm-lsp.mjs' }
        with_parser_add(function()
          error('ABI mismatch')
        end, function()
          local calls = capture_health()
          h.ok(find(calls, 'info', 'rebuild the parser'), 'expected the parser fix to say to rebuild')
          h.ok(find(calls, 'info', 'scripts/install.fish'), 'expected the parser fix to name install.fish')
        end)
      end)
    end)
  end)
end)

h.run()
