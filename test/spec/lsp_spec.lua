local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root
local NODE = vim.fn.exepath('node')
local TIMEOUT = 30000

-- The ftplugin starts tdm-lsp on its own when the plugin is installed; this
-- spec starts the worktree's server explicitly so it tests this checkout.
require('tandem').config.lsp = false

local SAMPLE = {
  'fn main(): void {',
  '  return;',
  '}',
}

local function fake_tandem(dir)
  return helpers.executable(
    dir .. '/fake-tandem',
    table.concat({
      '#!/bin/sh',
      'cmd="$1"',
      'file="$2"',
      'case "$cmd" in',
      '  check)',
      '    printf "%s:2:3: Type error: nope\\n" "$file" >&2',
      '    exit 1',
      '    ;;',
      '  lint)',
      '    printf "%s:2:3: Type error: nope\\n" "$file" >&2',
      '    printf "%s:3:1: warning: unused binding [unused-binding]\\n" "$file" >&2',
      '    exit 0',
      '    ;;',
      '  fmt)',
      '    printf "fn main(): void {\\n  return;\\n}\\n" > "$file"',
      '    exit 0',
      '    ;;',
      'esac',
      'exit 0',
    }, '\n') .. '\n'
  )
end

local function fake_compiler(path, message)
  return helpers.executable(
    path,
    table.concat({
      '#!/bin/sh',
      'case "$1" in',
      '  check)',
      '    printf "%s:2:3: Type error: ' .. message .. '\\n" "$2" >&2',
      '    exit 1',
      '    ;;',
      '  lint) exit 0 ;;',
      '  fmt) exit 0 ;;',
      'esac',
      'exit 0',
    }, '\n') .. '\n'
  )
end

local function fake_tandem_with_log(dir, log)
  return helpers.executable(
    dir .. '/fake-tandem',
    table.concat({
      '#!/bin/sh',
      'cmd="$1"',
      'file="$2"',
      'case "$cmd" in',
      '  check) exit 0 ;;',
      '  lint) exit 0 ;;',
      '  fmt)',
      '    printf "%s %s\\n" "$(dirname "$file")" "$(stat -c %a "$(dirname "$file")")" >> "' .. log .. '"',
      '    printf "fn main(): void {\\n  return;\\n}\\n" > "$file"',
      '    exit 0',
      '    ;;',
      'esac',
      'exit 0',
    }, '\n') .. '\n'
  )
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
  local ok, err = xpcall(fn, debug.traceback)
  tandem.config.lsp = saved_lsp
  tandem.config.lsp_command = saved_command
  if not ok then
    error(err, 0)
  end
end

local function start(dir, path)
  local buf = helpers.open(path)
  local client_id = vim.lsp.start({
    name = 'tdm-lsp',
    cmd = { NODE, root .. '/bin/tdm-lsp.mjs' },
    root_dir = dir,
  }, { bufnr = buf })
  h.ok(client_id ~= nil, 'vim.lsp.start returned nil')
  local client = vim.lsp.get_client_by_id(client_id)
  h.equal(client.config.cmd[2], root .. '/bin/tdm-lsp.mjs', 'expected the worktree tdm-lsp')
  return buf, client_id
end

local function stop(client_id)
  local client = vim.lsp.get_client_by_id(client_id)
  if client then
    client:stop(true)
  end
  vim.env.TANDEM_BIN = nil
end

h.describe('tdm-lsp', function()
  h.it('publishes check errors and lint warnings without duplicating the error', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local arrived = helpers.wait_for(function()
        return #vim.diagnostic.get(buf) > 0
      end, TIMEOUT)
      h.ok(arrived, 'no diagnostics arrived')
      local errors, warnings = {}, {}
      for _, diagnostic in ipairs(vim.diagnostic.get(buf)) do
        if diagnostic.severity == vim.diagnostic.severity.ERROR then
          errors[#errors + 1] = diagnostic
        elseif diagnostic.severity == vim.diagnostic.severity.WARN then
          warnings[#warnings + 1] = diagnostic
        end
      end
      h.equal(#errors, 1, 'expected one error from tandem check')
      h.equal(errors[1].message, 'Type error: nope')
      h.equal(errors[1].code, 'error')
      h.equal(errors[1].lnum, 1)
      h.equal(errors[1].col, 2)
      h.equal(#warnings, 1, 'expected one warning from tandem lint')
      h.equal(warnings[1].message, 'unused binding')
      h.equal(warnings[1].code, 'unused-binding')
      h.equal(warnings[1].lnum, 2)
      h.equal(warnings[1].col, 0)
      stop(client_id)
    end)
  end)

  h.it('formats the open document and returns null when it is already formatted', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void { return; }' })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local params = {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        options = { tabSize = 2, insertSpaces = true },
      }
      local first = client:request_sync('textDocument/formatting', params, TIMEOUT, buf)
      h.ok(first ~= nil and first.err == nil, 'formatting request failed: ' .. vim.inspect(first))
      h.ok(
        type(first.result) == 'table' and #first.result == 1,
        'expected one TextEdit, got ' .. vim.inspect(first.result)
      )
      h.equal(first.result[1].newText, 'fn main(): void {\n  return;\n}\n')
      helpers.set_lines(buf, { 'fn main(): void {', '  return;', '}', '' })
      local second = client:request_sync('textDocument/formatting', params, TIMEOUT, buf)
      h.ok(second ~= nil and second.err == nil, 'second formatting request failed: ' .. vim.inspect(second))
      h.equal(second.result, nil)
      stop(client_id)
    end)
  end)

  h.it('clears diagnostics when the document closes', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local arrived = helpers.wait_for(function()
        return #vim.diagnostic.get(buf) > 0
      end, TIMEOUT)
      h.ok(arrived, 'no diagnostics arrived')
      local client = vim.lsp.get_client_by_id(client_id)
      h.ok(client ~= nil, 'client disappeared')
      client:notify('textDocument/didClose', { textDocument = { uri = vim.uri_from_bufnr(buf) } })
      local cleared = helpers.wait_for(function()
        return #vim.diagnostic.get(buf) == 0
      end, TIMEOUT)
      h.ok(cleared, 'diagnostics were not cleared on close')
      stop(client_id)
    end)
  end)

  h.it('returns null when formatting a missing file and stays alive', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local missing = vim.uri_from_fname(dir .. '/missing.tdm')
      local response = client:request_sync('textDocument/formatting', {
        textDocument = { uri = missing },
        options = { tabSize = 2, insertSpaces = true },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'formatting a missing file failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      local params = {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        options = { tabSize = 2, insertSpaces = true },
      }
      local alive = client:request_sync('textDocument/formatting', params, TIMEOUT, buf)
      h.ok(alive ~= nil and alive.err == nil, 'server did not stay alive: ' .. vim.inspect(alive))
      h.ok(type(alive.result) == 'table', 'expected the server to format the open buffer')
      stop(client_id)
    end)
  end)

  h.it('ignores a malformed file URI without crashing', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/formatting', {
        textDocument = { uri = 'file://host/app.tdm' },
        options = { tabSize = 2, insertSpaces = true },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'malformed URI failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      client:notify('textDocument/didOpen', {
        textDocument = {
          uri = 'file://host/app.tdm',
          languageId = 'tandem',
          version = 1,
          text = 'fn main(): void {}',
        },
      })
      local params = {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        options = { tabSize = 2, insertSpaces = true },
      }
      local alive = client:request_sync('textDocument/formatting', params, TIMEOUT, buf)
      h.ok(alive ~= nil and alive.err == nil, 'server did not stay alive: ' .. vim.inspect(alive))
      stop(client_id)
    end)
  end)

  h.it('answers a malformed formatting request with an error and stays alive', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/formatting', {}, TIMEOUT, buf)
      h.ok(response ~= nil and response.err ~= nil, 'expected an error response, got ' .. vim.inspect(response))
      h.equal(response.err.code, -32603)
      local params = {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        options = { tabSize = 2, insertSpaces = true },
      }
      local alive = client:request_sync('textDocument/formatting', params, TIMEOUT, buf)
      h.ok(alive ~= nil and alive.err == nil, 'server did not stay alive: ' .. vim.inspect(alive))
      stop(client_id)
    end)
  end)

  h.it('formats in a private scratch directory and removes it', function()
    helpers.with_tempdir(function(dir)
      local log = dir .. '/fmt.log'
      vim.env.TANDEM_BIN = fake_tandem_with_log(dir, log)
      local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void { return; }' })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local params = {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        options = { tabSize = 2, insertSpaces = true },
      }
      local response = client:request_sync('textDocument/formatting', params, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'formatting failed: ' .. vim.inspect(response))
      h.ok(type(response.result) == 'table', 'expected one TextEdit, got ' .. vim.inspect(response.result))
      local recorded = vim.trim(helpers.read(log))
      local scratch_dir, mode = recorded:match('^(.-) (%d+)$')
      h.ok(scratch_dir ~= nil, 'expected the formatter to record the scratch directory, got ' .. vim.inspect(recorded))
      h.ok(scratch_dir ~= (vim.env.TMPDIR or '/tmp'), 'expected a private scratch directory, not the shared temp directory')
      h.ok(scratch_dir:find('tdm-lsp-', 1, true) ~= nil, 'expected the scratch directory to be named tdm-lsp-*')
      h.equal(mode, '700')
      h.equal(vim.fn.isdirectory(scratch_dir), 0, 'expected the scratch directory to be removed')
      stop(client_id)
    end)
  end)

  h.it('skips a non-executable compiler candidate and uses the next one', function()
    helpers.with_tempdir(function(dir)
      local home = dir .. '/home'
      local empty = dir .. '/empty'
      vim.fn.mkdir(empty, 'p')
      helpers.write(home .. '/projects/tandem/bin/tandem', '#!/bin/sh\necho wrong\n')
      fake_compiler(home .. '/tandem/bin/tandem', 'fallback')
      with_env({ HOME = home, PATH = empty, TANDEM_BIN = '' }, function()
        local path = helpers.write(dir .. '/app.tdm', SAMPLE)
        local buf, client_id = start(dir, path)
        local arrived = helpers.wait_for(function()
          return #vim.diagnostic.get(buf) > 0
        end, TIMEOUT)
        h.ok(arrived, 'no diagnostics arrived from the fallback compiler')
        h.equal(vim.diagnostic.get(buf)[1].message, 'Type error: fallback')
        stop(client_id)
      end)
    end)
  end)

  h.it('finds the compiler in the .capy checkout', function()
    helpers.with_tempdir(function(dir)
      local home = dir .. '/home'
      local empty = dir .. '/empty'
      vim.fn.mkdir(empty, 'p')
      fake_compiler(home .. '/.capy/projects/tandem/tandem/bin/tandem', 'capy')
      with_env({ HOME = home, PATH = empty, TANDEM_BIN = '' }, function()
        local path = helpers.write(dir .. '/app.tdm', SAMPLE)
        local buf, client_id = start(dir, path)
        local arrived = helpers.wait_for(function()
          return #vim.diagnostic.get(buf) > 0
        end, TIMEOUT)
        h.ok(arrived, 'no diagnostics arrived from the .capy compiler')
        h.equal(vim.diagnostic.get(buf)[1].message, 'Type error: capy')
        stop(client_id)
      end)
    end)
  end)

  h.it('restarts tdm-lsp after the client stops', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      with_lsp_config(function()
        local tandem = require('tandem')
        tandem.config.lsp = true
        tandem.config.lsp_command = { NODE, root .. '/bin/tdm-lsp.mjs' }
        local path = helpers.write(dir .. '/app.tdm', SAMPLE)
        local buf = helpers.open(path)
        tandem.start_lsp(buf)
        local started = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) > 0
        end, TIMEOUT)
        h.ok(started, 'first client did not start')
        local first = vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' })[1]
        first:stop(true)
        local stopped = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) == 0
        end, TIMEOUT)
        h.ok(stopped, 'client did not stop')
        tandem.start_lsp(buf)
        local restarted = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) > 0
        end, TIMEOUT)
        h.ok(restarted, 'client did not restart')
        local second = vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' })[1]
        h.ok(second.id ~= first.id, 'expected a new client')
        second:stop(true)
      end)
      vim.env.TANDEM_BIN = nil
    end)
  end)

  h.it('does not start a second tdm-lsp while one is running', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      with_lsp_config(function()
        local tandem = require('tandem')
        tandem.config.lsp = true
        tandem.config.lsp_command = { NODE, root .. '/bin/tdm-lsp.mjs' }
        local path = helpers.write(dir .. '/app.tdm', SAMPLE)
        local buf = helpers.open(path)
        tandem.start_lsp(buf)
        local started = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) > 0
        end, TIMEOUT)
        h.ok(started, 'client did not start')
        tandem.start_lsp(buf)
        vim.wait(200)
        h.equal(#vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }), 1)
        vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' })[1]:stop(true)
      end)
      vim.env.TANDEM_BIN = nil
    end)
  end)

  h.it('stops tdm-lsp when setup() disables lsp', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      with_lsp_config(function()
        local tandem = require('tandem')
        tandem.config.lsp = true
        tandem.config.lsp_command = { NODE, root .. '/bin/tdm-lsp.mjs' }
        local path = helpers.write(dir .. '/app.tdm', SAMPLE)
        local buf = helpers.open(path)
        tandem.start_lsp(buf)
        local started = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) > 0
        end, TIMEOUT)
        h.ok(started, 'client did not start')
        tandem.setup({ lsp = false })
        local stopped = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) == 0
        end, TIMEOUT)
        h.ok(stopped, 'client did not stop')
      end)
      vim.env.TANDEM_BIN = nil
    end)
  end)

  h.it('starts tdm-lsp again when setup() re-enables lsp', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      with_lsp_config(function()
        local tandem = require('tandem')
        tandem.config.lsp = false
        tandem.config.lsp_command = { NODE, root .. '/bin/tdm-lsp.mjs' }
        local path = helpers.write(dir .. '/app.tdm', SAMPLE)
        local buf = helpers.open(path)
        h.equal(#vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }), 0)
        tandem.setup({ lsp = true })
        local started = helpers.wait_for(function()
          return #vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }) > 0
        end, TIMEOUT)
        h.ok(started, 'client did not start after setup')
        vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' })[1]:stop(true)
      end)
      vim.env.TANDEM_BIN = nil
    end)
  end)

  h.it('ignores an unnamed buffer in start_lsp', function()
    with_lsp_config(function()
      local tandem = require('tandem')
      tandem.config.lsp = true
      tandem.config.lsp_command = { NODE, root .. '/bin/tdm-lsp.mjs' }
      local buf = vim.api.nvim_create_buf(true, false)
      tandem.start_lsp(buf)
      vim.wait(200)
      h.equal(#vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }), 0)
      vim.api.nvim_buf_delete(buf, { force = true })
    end)
  end)

  h.it('does not start tdm-lsp when lsp is disabled', function()
    helpers.with_tempdir(function(dir)
      with_lsp_config(function()
        local tandem = require('tandem')
        tandem.config.lsp = false
        tandem.config.lsp_command = { NODE, root .. '/bin/tdm-lsp.mjs' }
        local path = helpers.write(dir .. '/app.tdm', SAMPLE)
        local buf = helpers.open(path)
        tandem.start_lsp(buf)
        vim.wait(200)
        h.equal(#vim.lsp.get_clients({ bufnr = buf, name = 'tdm-lsp' }), 0)
      end)
    end)
  end)
end)

h.run()
