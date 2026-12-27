local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root
local NODE = vim.fn.exepath('node')
local TIMEOUT = 30000

local function fake_tandem(dir)
  return helpers.executable(dir .. '/fake-tandem', '#!/bin/sh\nexit 0\n')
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

local function with_lsp_config(fn)
  local tandem = require('tandem')
  local saved_lsp = tandem.config.lsp
  local saved_command = tandem.config.lsp_command
  local saved_bin = vim.env.TANDEM_BIN
  local ok, err = xpcall(fn, debug.traceback)
  tandem.config.lsp = saved_lsp
  tandem.config.lsp_command = saved_command
  vim.env.TANDEM_BIN = saved_bin
  if not ok then
    error(err, 0)
  end
end

local function stop_all()
  for _, client in ipairs(vim.lsp.get_clients({ name = 'tdm-lsp' })) do
    client:stop(true)
  end
end

local function open_with_lsp(dir, path)
  vim.env.TANDEM_BIN = fake_tandem(dir)
  local tandem = require('tandem')
  tandem.config.lsp = true
  tandem.config.lsp_command = { NODE, root .. '/bin/tdm-lsp.mjs' }
  local buf = helpers.open(path)
  local started = helpers.wait_for(function()
    return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) > 0
  end, TIMEOUT)
  h.ok(started, 'client did not start')
  return buf, vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' })[1]
end

h.describe('tandem lsp commands', function()
  h.it('stops the tdm-lsp client attached to a buffer', function()
    with_lsp_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = open_with_lsp(dir, path)
        h.ok(tandem.stop_lsp(buf), 'expected stop_lsp to report a stopped client')
        local stopped = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) == 0
        end, TIMEOUT)
        h.ok(stopped, 'client did not stop')
        stop_all()
      end)
    end)
  end)

  h.it('starts a new client after stop_lsp', function()
    with_lsp_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf, first = open_with_lsp(dir, path)
        tandem.stop_lsp(buf)
        local stopped = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) == 0
        end, TIMEOUT)
        h.ok(stopped, 'client did not stop')
        local id = tandem.start_lsp(buf)
        h.ok(id ~= nil, 'expected start_lsp to return a client id')
        local started = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) > 0
        end, TIMEOUT)
        h.ok(started, 'client did not start again')
        local second = vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' })[1]
        h.ok(second.id ~= first.id, 'expected a new client')
        stop_all()
      end)
    end)
  end)

  h.it('restarts the client with a new id', function()
    with_lsp_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf, first = open_with_lsp(dir, path)
        local id = tandem.restart_lsp(buf)
        h.ok(id ~= nil, 'expected restart_lsp to return a client id')
        local restarted = helpers.wait_for(function()
          local clients = vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' })
          return #clients == 1 and clients[1].id ~= first.id
        end, TIMEOUT)
        h.ok(restarted, 'client did not restart')
        stop_all()
      end)
    end)
  end)

  h.it('reports when restart_lsp is called with lsp disabled', function()
    with_lsp_config(function()
      local tandem = require('tandem')
      tandem.config.lsp = false
      local ok, err = tandem.restart_lsp(0)
      h.equal(ok, false)
      h.contains(err, 'disabled')
    end)
  end)

  h.it('reports when restart_lsp has no language server command', function()
    with_lsp_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.lsp = true
        tandem.config.lsp_command = nil
        local empty = dir .. '/empty'
        vim.fn.mkdir(empty, 'p')
        with_env({ PATH = empty }, function()
          local ok, err = tandem.restart_lsp(0)
          h.equal(ok, false)
          h.contains(err, 'language server')
        end)
      end)
    end)
  end)

  h.it('reports when start_lsp is called with lsp disabled', function()
    with_lsp_config(function()
      local tandem = require('tandem')
      tandem.config.lsp = false
      local id, err = tandem.start_lsp(0)
      h.equal(id, nil)
      h.contains(err, 'disabled')
    end)
  end)

  h.it('reports when start_lsp has no language server command', function()
    with_lsp_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.lsp = true
        tandem.config.lsp_command = nil
        local empty = dir .. '/empty'
        vim.fn.mkdir(empty, 'p')
        with_env({ PATH = empty }, function()
          local id, err = tandem.start_lsp(0)
          h.equal(id, nil)
          h.contains(err, 'language server')
        end)
      end)
    end)
  end)

  h.it('reports an unnamed buffer in start_lsp', function()
    with_lsp_config(function()
      local tandem = require('tandem')
      tandem.config.lsp = true
      tandem.config.lsp_command = { NODE, root .. '/bin/tdm-lsp.mjs' }
      local buf = vim.api.nvim_create_buf(true, false)
      local id, err = tandem.start_lsp(buf)
      vim.api.nvim_buf_delete(buf, { force = true })
      h.equal(id, nil)
      h.contains(err, 'file name')
    end)
  end)

  h.it(':TandemLspStart starts a client for the current buffer', function()
    with_lsp_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        vim.env.TANDEM_BIN = fake_tandem(dir)
        tandem.config.lsp = false
        tandem.config.lsp_command = { NODE, root .. '/bin/tdm-lsp.mjs' }
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        h.equal(#vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }), 0)
        tandem.config.lsp = true
        vim.cmd('TandemLspStart')
        local started = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) > 0
        end, TIMEOUT)
        h.ok(started, 'client did not start')
        stop_all()
      end)
    end)
  end)

  h.it(':TandemLspStop stops the client for the current buffer', function()
    with_lsp_config(function()
      helpers.with_tempdir(function(dir)
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf = open_with_lsp(dir, path)
        vim.cmd('TandemLspStop')
        local stopped = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) == 0
        end, TIMEOUT)
        h.ok(stopped, 'client did not stop')
        stop_all()
      end)
    end)
  end)

  h.it(':TandemLspRestart restarts the client for the current buffer', function()
    with_lsp_config(function()
      helpers.with_tempdir(function(dir)
        local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
        local buf, first = open_with_lsp(dir, path)
        vim.cmd('TandemLspRestart')
        local restarted = helpers.wait_for(function()
          local clients = vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' })
          return #clients == 1 and clients[1].id ~= first.id
        end, TIMEOUT)
        h.ok(restarted, 'client did not restart')
        stop_all()
      end)
    end)
  end)

  h.it(':TandemLspRestart reports when lsp is disabled', function()
    with_lsp_config(function()
      local tandem = require('tandem')
      tandem.config.lsp = false
      local messages = {}
      local original_notify = vim.notify
      vim.notify = function(message, level)
        messages[#messages + 1] = { message = message, level = level }
      end
      local ok, err = pcall(vim.cmd, 'TandemLspRestart')
      vim.notify = original_notify
      h.ok(ok, 'command raised: ' .. tostring(err))
      h.equal(#messages, 1)
      h.contains(messages[1].message, 'disabled')
      h.equal(messages[1].level, vim.log.levels.ERROR)
    end)
  end)
end)

h.run()
