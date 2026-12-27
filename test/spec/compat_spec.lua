local h = require('test.harness')
local helpers = require('test.helpers')

h.describe('Neovim 0.9 compatibility', function()
  h.it('health helpers use the new API when present', function()
    local compat = require('tandem.compat')
    local calls = {}
    local saved = vim.health
    vim.health = {
      start = function(message)
        calls[#calls + 1] = 'start:' .. message
      end,
      ok = function(message)
        calls[#calls + 1] = 'ok:' .. message
      end,
      info = function(message)
        calls[#calls + 1] = 'info:' .. message
      end,
      error = function(message)
        calls[#calls + 1] = 'error:' .. message
      end,
    }
    local ok, err = pcall(function()
      compat.health_start('t')
      compat.health_ok('o')
      compat.health_info('i')
      compat.health_error('e')
    end)
    vim.health = saved
    h.ok(ok, tostring(err))
    h.equal(calls, { 'start:t', 'ok:o', 'info:i', 'error:e' })
  end)

  h.it('health helpers fall back to report_* on Neovim 0.9', function()
    local compat = require('tandem.compat')
    local calls = {}
    local saved = vim.health
    vim.health = {
      report_start = function(message)
        calls[#calls + 1] = 'start:' .. message
      end,
      report_ok = function(message)
        calls[#calls + 1] = 'ok:' .. message
      end,
      report_info = function(message)
        calls[#calls + 1] = 'info:' .. message
      end,
      report_error = function(message)
        calls[#calls + 1] = 'error:' .. message
      end,
    }
    local ok, err = pcall(function()
      compat.health_start('t')
      compat.health_ok('o')
      compat.health_info('i')
      compat.health_error('e')
    end)
    vim.health = saved
    h.ok(ok, tostring(err))
    h.equal(calls, { 'start:t', 'ok:o', 'info:i', 'error:e' })
  end)

  h.it('lsp_clients falls back to get_active_clients on Neovim 0.9', function()
    local compat = require('tandem.compat')
    local saved_new = vim.lsp.get_clients
    local saved_old = vim.lsp.get_active_clients
    local seen
    vim.lsp.get_clients = nil
    vim.lsp.get_active_clients = function(filter)
      seen = filter
      return { { id = 1 } }
    end
    local ok, result = pcall(compat.lsp_clients, { name = 'tdm-lsp' })
    vim.lsp.get_clients = saved_new
    vim.lsp.get_active_clients = saved_old
    h.ok(ok, tostring(result))
    h.equal(result, { { id = 1 } })
    h.equal(seen, { name = 'tdm-lsp' })
  end)

  h.it('fs_root falls back to walking parents on Neovim 0.9', function()
    local compat = require('tandem.compat')
    helpers.with_tempdir(function(dir)
      vim.fn.mkdir(dir .. '/project/.git', 'p')
      local path = helpers.write(dir .. '/project/src/app.tdm', { 'fn main(): void {}' })
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_name(buf, path)
      local saved = vim.fs.root
      vim.fs.root = nil
      local ok, root = pcall(compat.fs_root, buf, { '.git', 'package.tdm' })
      vim.fs.root = saved
      h.ok(ok, tostring(root))
      h.equal(root, dir .. '/project')
    end)
  end)

  h.it(':checkhealth tandem runs with the Neovim 0.9 health API', function()
    local calls = {}
    local saved = vim.health
    vim.health = {
      report_start = function(message)
        calls[#calls + 1] = { kind = 'start', message = message }
      end,
      report_ok = function(message)
        calls[#calls + 1] = { kind = 'ok', message = message }
      end,
      report_info = function(message)
        calls[#calls + 1] = { kind = 'info', message = message }
      end,
      report_warn = function(message)
        calls[#calls + 1] = { kind = 'warn', message = message }
      end,
      report_error = function(message)
        calls[#calls + 1] = { kind = 'error', message = message }
      end,
    }
    local ok, err = pcall(require('tandem.health').check)
    vim.health = saved
    h.ok(ok, 'checkhealth raised: ' .. tostring(err))
    h.equal(calls[1].kind, 'start')
    h.equal(calls[1].message, 'tandem: Neovim integration')
    local found = false
    for _, call in ipairs(calls) do
      if call.kind == 'ok' and call.message:find('query injections loaded', 1, true) then
        found = true
      end
    end
    h.ok(found, 'expected the injections query line')
  end)

  h.it(':TandemInfo runs with the Neovim 0.9 LSP API', function()
    local tandem = require('tandem')
    local saved_config = vim.deepcopy(tandem.config)
    local saved_new = vim.lsp.get_clients
    local saved_old = vim.lsp.get_active_clients
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
      tandem.config.lsp = false
      helpers.open(path)
      vim.lsp.get_clients = nil
      vim.lsp.get_active_clients = function()
        return {}
      end
      vim.cmd('messages clear')
      local ok, err = pcall(vim.cmd, 'TandemInfo')
      vim.lsp.get_clients = saved_new
      vim.lsp.get_active_clients = saved_old
      tandem.config = saved_config
      h.ok(ok, 'TandemInfo raised: ' .. tostring(err))
      local messages = vim.fn.execute('messages')
      h.contains(messages, 'filetype=tdm')
      h.contains(messages, 'lsp=off')
    end)
  end)

  h.it('start_lsp finds the project root with the Neovim 0.9 fs API', function()
    local tandem = require('tandem')
    local saved_config = vim.deepcopy(tandem.config)
    local saved_root = vim.fs.root
    local saved_start = vim.lsp.start
    helpers.with_tempdir(function(dir)
      vim.fn.mkdir(dir .. '/project/.git', 'p')
      local path = helpers.write(dir .. '/project/src/app.tdm', { 'fn main(): void {}' })
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_name(buf, path)
      local captured
      vim.fs.root = nil
      vim.lsp.start = function(opts)
        captured = opts
        return 1
      end
      tandem.config.lsp = true
      tandem.config.lsp_command = { 'true' }
      local ok, err = pcall(tandem.start_lsp, buf)
      vim.fs.root = saved_root
      vim.lsp.start = saved_start
      tandem.config = saved_config
      h.ok(ok, 'start_lsp raised: ' .. tostring(err))
      h.ok(captured ~= nil, 'vim.lsp.start was not called')
      h.equal(captured.root_dir, dir .. '/project')
    end)
  end)
end)

h.run()
