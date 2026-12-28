local h = require('test.harness')
local helpers = require('test.helpers')

local function with_config(fn)
  local tandem = require('tandem')
  local saved = vim.deepcopy(tandem.config)
  local ok, err = xpcall(fn, debug.traceback)
  tandem.config = saved
  tandem.repl_stop()
  if not ok then
    error(err, 0)
  end
end

-- A stand-in for `tandem repl`: echo every line the terminal sends it, prefixed
-- with `> `, so a spec can see the line reached the process.
local function fake_repl(dir)
  return helpers.executable(
    dir .. '/tandem',
    '#!/bin/sh\nwhile IFS= read -r line; do\n  echo "> $line"\ndone\n'
  )
end

local function terminal_text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
end

local function wait_for_text(buf, needle)
  return helpers.wait_for(function()
    return terminal_text(buf):find(needle, 1, true) ~= nil
  end, 5000)
end

local function terminal_buffers()
  local found = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buftype == 'terminal' then
      found[#found + 1] = buf
    end
  end
  return found
end

local function package_dir(dir)
  helpers.write(dir .. '/package.tdm', {
    'name = "geometry"',
    'entry = "src/main.tdm"',
    'deps = []',
  })
  return helpers.write(dir .. '/src/app.tdm', { 'const a = 1;', 'a + 2' })
end

h.describe('tandem repl', function()
  h.it('builds a tandem repl command for the package directory', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local compiler = fake_repl(dir)
        tandem.config.compiler = compiler
        local path = package_dir(dir)
        local buf = helpers.open(path)
        local command, cwd = tandem.repl_command(buf)
        h.equal(command, { compiler, 'repl' })
        h.equal(cwd, dir)
      end)
    end)
  end)

  h.it('reports a missing compiler before starting the repl', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = dir .. '/missing-tandem'
        local path = package_dir(dir)
        local buf = helpers.open(path)
        local command, err = tandem.repl_command(buf)
        h.equal(command, nil)
        h.contains(err, 'compiler')
        h.contains(err, 'not executable')
      end)
    end)
  end)

  h.it('opens a terminal buffer for the repl', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = fake_repl(dir)
        local buf = helpers.open(package_dir(dir))
        local repl = tandem.repl_start(buf)
        h.ok(type(repl) == 'number', 'expected a repl buffer, got ' .. vim.inspect(repl))
        h.equal(vim.bo[repl].buftype, 'terminal')
        h.equal(vim.bo[repl].filetype, 'tandem-repl')
        h.equal(vim.api.nvim_buf_get_name(repl), 'tandem-repl://' .. dir)
        h.equal(tandem.repl_buf(), repl)
      end)
    end)
  end)

  h.it('focuses the running repl instead of starting a second one', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = fake_repl(dir)
        local buf = helpers.open(package_dir(dir))
        local first = tandem.repl_start(buf)
        vim.cmd('wincmd p')
        local second = tandem.repl_start(buf)
        h.equal(second, first)
        h.equal(vim.api.nvim_get_current_buf(), first)
        h.equal(#terminal_buffers(), 1)
      end)
    end)
  end)

  h.it('sends a line to the running repl', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = fake_repl(dir)
        local buf = helpers.open(package_dir(dir))
        local repl = tandem.repl_start(buf)
        local ok, err = tandem.repl_send({ '1 + 2' })
        h.ok(ok, 'repl_send failed: ' .. vim.inspect(err))
        h.ok(wait_for_text(repl, '> 1 + 2'), 'expected the repl to answer, got: ' .. terminal_text(repl))
      end)
    end)
  end)

  h.it('reports that no repl is running', function()
    with_config(function()
      local tandem = require('tandem')
      local ok, err = tandem.repl_send({ '1 + 2' })
      h.equal(ok, false)
      h.contains(err, 'no REPL is running')
    end)
  end)

  h.it('stops the session and forgets the buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = fake_repl(dir)
        local buf = helpers.open(package_dir(dir))
        local repl = tandem.repl_start(buf)
        h.ok(tandem.repl_stop())
        h.equal(tandem.repl_buf(), nil)
        h.equal(vim.api.nvim_buf_is_valid(repl), false)
      end)
    end)
  end)

  h.it('reports when there is no repl to stop', function()
    with_config(function()
      local tandem = require('tandem')
      local ok, err = tandem.repl_stop()
      h.equal(ok, false)
      h.contains(err, 'no REPL is running')
    end)
  end)

  h.it('starts a new session after the previous one stopped', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = fake_repl(dir)
        local buf = helpers.open(package_dir(dir))
        local first = tandem.repl_start(buf)
        tandem.repl_stop()
        local second = tandem.repl_start(buf)
        h.ok(type(second) == 'number', 'expected a new repl buffer')
        h.ok(second ~= first, 'expected a different buffer for the new session')
        h.equal(tandem.repl_buf(), second)
      end)
    end)
  end)

  h.it('forgets a session whose process exited', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = helpers.executable(
          dir .. '/tandem',
          '#!/bin/sh\necho "leaving"\nexit 0\n'
        )
        local buf = helpers.open(package_dir(dir))
        local repl = tandem.repl_start(buf)
        h.ok(wait_for_text(repl, 'leaving'), 'expected the process output')
        h.ok(helpers.wait_for(function()
          return tandem.repl_buf() == nil
        end, 5000), 'expected the finished session to be forgotten')
      end)
    end)
  end)

  h.it('defines :TandemRepl and starts the session', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = fake_repl(dir)
        helpers.open(package_dir(dir))
        local ok, raised = pcall(vim.cmd, 'TandemRepl')
        h.ok(ok, 'TandemRepl raised: ' .. tostring(raised))
        local repl = tandem.repl_buf()
        h.ok(repl, 'expected :TandemRepl to start a terminal')
        h.equal(vim.bo[repl].filetype, 'tandem-repl')
      end)
    end)
  end)

  h.it('sends the current line with :TandemReplSend', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = fake_repl(dir)
        local buf = helpers.open(package_dir(dir))
        local repl = tandem.repl_start(buf)
        vim.cmd('wincmd p')
        h.equal(vim.api.nvim_get_current_buf(), buf)
        vim.api.nvim_win_set_cursor(0, { 2, 0 })
        vim.cmd('TandemReplSend')
        h.ok(wait_for_text(repl, '> a + 2'), 'expected the line under the cursor, got: ' .. terminal_text(repl))
      end)
    end)
  end)

  h.it('sends a range with :TandemReplSend', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = fake_repl(dir)
        local buf = helpers.open(package_dir(dir))
        local repl = tandem.repl_start(buf)
        vim.cmd('wincmd p')
        vim.cmd('1,2TandemReplSend')
        h.ok(wait_for_text(repl, '> const a = 1;'), 'expected the first line, got: ' .. terminal_text(repl))
        h.ok(wait_for_text(repl, '> a + 2'), 'expected the second line, got: ' .. terminal_text(repl))
      end)
    end)
  end)

  h.it('notifies when :TandemReplSend has no repl', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = fake_repl(dir)
        helpers.open(package_dir(dir))
        local messages = {}
        local original = vim.notify
        vim.notify = function(msg, level)
          messages[#messages + 1] = { msg = msg, level = level }
        end
        local ok, raised = pcall(vim.cmd, 'TandemReplSend')
        vim.notify = original
        h.ok(ok, 'TandemReplSend raised: ' .. tostring(raised))
        h.equal(#messages, 1, 'expected one error notification, got ' .. vim.inspect(messages))
        h.contains(messages[1].msg, 'no REPL is running')
        h.equal(messages[1].level, vim.log.levels.ERROR)
      end)
    end)
  end)

  h.it('stops the session with :TandemReplStop', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = fake_repl(dir)
        local buf = helpers.open(package_dir(dir))
        tandem.repl_start(buf)
        local ok, raised = pcall(vim.cmd, 'TandemReplStop')
        h.ok(ok, 'TandemReplStop raised: ' .. tostring(raised))
        h.equal(tandem.repl_buf(), nil)
      end)
    end)
  end)

  h.it('notifies when :TandemRepl has no compiler', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.compiler = dir .. '/missing-tandem'
        helpers.open(package_dir(dir))
        local messages = {}
        local original = vim.notify
        vim.notify = function(msg, level)
          messages[#messages + 1] = { msg = msg, level = level }
        end
        local ok, raised = pcall(vim.cmd, 'TandemRepl')
        vim.notify = original
        h.ok(ok, 'TandemRepl raised: ' .. tostring(raised))
        h.equal(#messages, 1, 'expected one error notification, got ' .. vim.inspect(messages))
        h.contains(messages[1].msg, 'not executable')
        h.equal(tandem.repl_buf(), nil)
      end)
    end)
  end)

end)

h.run()
