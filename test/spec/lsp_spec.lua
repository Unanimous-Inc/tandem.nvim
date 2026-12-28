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

local function completion_item(items, label)
  for _, item in ipairs(items or {}) do
    if item.label == label then
      return item
    end
  end
  return nil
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

-- A compiler whose answers change with the file on disk: the unused-binding
-- warning goes away once the binding is renamed to _unused, and the missing
-- semicolon error goes away once the let line ends in ';'.
local function fake_tandem_quickfix(dir)
  return helpers.executable(
    dir .. '/fake-tandem',
    table.concat({
      '#!/bin/sh',
      'cmd="$1"',
      'file="$2"',
      'case "$cmd" in',
      '  check)',
      '    if grep -q "let x: number = 1$" "$file"; then',
      '      printf "%s:3:3: Expected \';\' after let declaration but found \'println\'\\n" "$file" >&2',
      '      exit 1',
      '    fi',
      '    exit 0',
      '    ;;',
      '  lint)',
      '    if grep -q "const unused" "$file"; then',
      '      printf "%s:2:3: warning: \'unused\' is never used [unused-binding]\\n" "$file" >&2',
      '    fi',
      '    exit 0',
      '    ;;',
      '  fmt) exit 0 ;;',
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

local SEMANTIC_TOKEN_TYPES = {
  'namespace',
  'class',
  'enum',
  'interface',
  'type',
  'function',
  'property',
  'parameter',
  'variable',
}

local function decode_semantic_tokens(data)
  local tokens = {}
  local line, character = 0, 0
  for i = 1, #data, 5 do
    local delta_line = data[i]
    local delta_start = data[i + 1]
    line = line + delta_line
    character = delta_line == 0 and character + delta_start or delta_start
    table.insert(tokens, {
      line = line,
      character = character,
      length = data[i + 2],
      type = SEMANTIC_TOKEN_TYPES[data[i + 3] + 1],
      modifiers = data[i + 4],
    })
  end
  return tokens
end

local function semantic_token(tokens, line, character)
  for _, token in ipairs(tokens) do
    if token.line == line and token.character == character then
      return token
    end
  end
  return nil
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

  h.it('advertises quick fixes and renames an unused binding', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem_quickfix(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main() {',
        '  const unused = 1;',
        '  println(2);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.codeActionProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise codeActionProvider')
      local arrived = helpers.wait_for(function()
        return #vim.diagnostic.get(buf) > 0
      end, TIMEOUT)
      h.ok(arrived, 'no diagnostics arrived')
      local warning
      for _, diagnostic in ipairs(vim.diagnostic.get(buf)) do
        if diagnostic.code == 'unused-binding' then
          warning = diagnostic
        end
      end
      h.ok(warning ~= nil, 'expected the unused-binding warning, got ' .. vim.inspect(vim.diagnostic.get(buf)))
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/codeAction', {
        textDocument = { uri = uri },
        range = {
          start = { line = warning.lnum, character = warning.col },
          ['end'] = { line = warning.lnum, character = warning.col + 1 },
        },
        context = {
          diagnostics = {
            {
              range = {
                start = { line = warning.lnum, character = warning.col },
                ['end'] = { line = warning.lnum, character = warning.col + 1 },
              },
              severity = 2,
              code = warning.code,
              message = warning.message,
            },
          },
        },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'codeAction request failed: ' .. vim.inspect(response))
      h.equal(#response.result, 1, 'expected one quick fix, got ' .. vim.inspect(response.result))
      local action = response.result[1]
      h.equal(action.title, "Rename 'unused' to '_unused'")
      h.equal(action.kind, 'quickfix')
      local edits = action.edit.changes[uri]
      h.equal(#edits, 1)
      h.equal(edits[1].newText, '_unused')
      h.equal(edits[1].range.start.line, 1)
      h.equal(edits[1].range.start.character, 8)
      h.equal(edits[1].range['end'].character, 14)
      vim.lsp.util.apply_text_edits(edits, buf, 'utf-8')
      h.equal(vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1], '  const _unused = 1;')
      vim.cmd('write')
      local cleared = helpers.wait_for(function()
        return #vim.diagnostic.get(buf) == 0
      end, TIMEOUT)
      h.ok(cleared, 'the warning did not clear after the rename: ' .. vim.inspect(vim.diagnostic.get(buf)))
      stop(client_id)
    end)
  end)

  h.it('offers a quick fix that inserts a missing semicolon', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem_quickfix(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main() {',
        '  let x: number = 1',
        '  println(x);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local arrived = helpers.wait_for(function()
        return #vim.diagnostic.get(buf) > 0
      end, TIMEOUT)
      h.ok(arrived, 'no diagnostics arrived')
      local missing
      for _, diagnostic in ipairs(vim.diagnostic.get(buf)) do
        if diagnostic.message:find("Expected ';'", 1, true) then
          missing = diagnostic
        end
      end
      h.ok(missing ~= nil, 'expected the missing-semicolon error, got ' .. vim.inspect(vim.diagnostic.get(buf)))
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/codeAction', {
        textDocument = { uri = uri },
        range = {
          start = { line = missing.lnum, character = missing.col },
          ['end'] = { line = missing.lnum, character = missing.col + 1 },
        },
        context = {
          diagnostics = {
            {
              range = {
                start = { line = missing.lnum, character = missing.col },
                ['end'] = { line = missing.lnum, character = missing.col + 1 },
              },
              severity = 1,
              code = missing.code,
              message = missing.message,
            },
          },
        },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'codeAction request failed: ' .. vim.inspect(response))
      h.equal(#response.result, 1, 'expected one quick fix, got ' .. vim.inspect(response.result))
      local action = response.result[1]
      h.equal(action.title, "Insert ';' at the end of line 2")
      h.equal(action.kind, 'quickfix')
      local edits = action.edit.changes[uri]
      h.equal(#edits, 1)
      h.equal(edits[1].newText, ';')
      h.equal(edits[1].range.start.line, 1)
      h.equal(edits[1].range.start.character, 19)
      vim.lsp.util.apply_text_edits(edits, buf, 'utf-8')
      h.equal(vim.api.nvim_buf_get_lines(buf, 1, 2, false)[1], '  let x: number = 1;')
      vim.cmd('write')
      local cleared = helpers.wait_for(function()
        return #vim.diagnostic.get(buf) == 0
      end, TIMEOUT)
      h.ok(cleared, 'the error did not clear after the insert: ' .. vim.inspect(vim.diagnostic.get(buf)))
      stop(client_id)
    end)
  end)

  h.it('filters quick fixes by the requested kind and range', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem_quickfix(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main() {',
        '  const unused = 1;',
        '  println(2);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local arrived = helpers.wait_for(function()
        return #vim.diagnostic.get(buf) > 0
      end, TIMEOUT)
      h.ok(arrived, 'no diagnostics arrived')
      local uri = vim.uri_from_bufnr(buf)
      local refactor = client:request_sync('textDocument/codeAction', {
        textDocument = { uri = uri },
        range = { start = { line = 1, character = 2 }, ['end'] = { line = 1, character = 8 } },
        context = { diagnostics = {}, only = { 'refactor' } },
      }, TIMEOUT, buf)
      h.ok(refactor ~= nil and refactor.err == nil, 'refactor request failed: ' .. vim.inspect(refactor))
      h.equal(refactor.result, {})
      local elsewhere = client:request_sync('textDocument/codeAction', {
        textDocument = { uri = uri },
        range = { start = { line = 3, character = 0 }, ['end'] = { line = 3, character = 1 } },
        context = { diagnostics = {} },
      }, TIMEOUT, buf)
      h.ok(elsewhere ~= nil and elsewhere.err == nil, 'range request failed: ' .. vim.inspect(elsewhere))
      h.equal(elsewhere.result, {})
      local in_range = client:request_sync('textDocument/codeAction', {
        textDocument = { uri = uri },
        range = { start = { line = 1, character = 2 }, ['end'] = { line = 1, character = 8 } },
        context = { diagnostics = {} },
      }, TIMEOUT, buf)
      h.ok(in_range ~= nil and in_range.err == nil, 'in-range request failed: ' .. vim.inspect(in_range))
      h.equal(#in_range.result, 1, 'expected one quick fix in range, got ' .. vim.inspect(in_range.result))
      h.equal(in_range.result[1].title, "Rename 'unused' to '_unused'")
      stop(client_id)
    end)
  end)

  h.it('advertises hover and definition and answers hover from declarations', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number {',
        '  const total = a + b;',
        '  return total;',
        '}',
        'const value = add(1, 2);',
        'println(missing);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.hoverProvider ~= nil
          and client.server_capabilities.definitionProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise hoverProvider and definitionProvider')
      local uri = vim.uri_from_bufnr(buf)
      local function hover(line, character)
        local response = client:request_sync('textDocument/hover', {
          textDocument = { uri = uri },
          position = { line = line, character = character },
        }, TIMEOUT, buf)
        h.ok(response ~= nil and response.err == nil, 'hover request failed: ' .. vim.inspect(response))
        return response.result
      end
      local call = hover(4, 15)
      h.ok(call ~= nil, 'hover on the call returned nil')
      h.contains(call.contents.value, 'fn add(a: number, b: number): number')
      h.equal(call.range.start.line, 4)
      h.equal(call.range.start.character, 14)
      h.equal(call.range['end'].character, 17)
      local parameter = hover(1, 16)
      h.ok(parameter ~= nil, 'hover on the parameter returned nil')
      h.contains(parameter.contents.value, 'a: number')
      local local_binding = hover(2, 10)
      h.ok(local_binding ~= nil, 'hover on the local returned nil')
      h.contains(local_binding.contents.value, 'const total = a + b;')
      h.equal(hover(5, 9), nil, 'hover on an unknown name should be nil')
      stop(client_id)
    end)
  end)

  h.it('answers definition from declarations', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number {',
        '  const total = a + b;',
        '  return total;',
        '}',
        'const value = add(1, 2);',
        'println(missing);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local function definition(line, character)
        local response = client:request_sync('textDocument/definition', {
          textDocument = { uri = uri },
          position = { line = line, character = character },
        }, TIMEOUT, buf)
        h.ok(response ~= nil and response.err == nil, 'definition request failed: ' .. vim.inspect(response))
        return response.result
      end
      local call = definition(4, 15)
      h.ok(call ~= nil, 'definition on the call returned nil')
      h.equal(call.uri, uri)
      h.equal(call.range.start.line, 0)
      h.equal(call.range.start.character, 3)
      h.equal(call.range['end'].character, 6)
      local parameter = definition(1, 16)
      h.ok(parameter ~= nil, 'definition on the parameter returned nil')
      h.equal(parameter.range.start.line, 0)
      h.equal(parameter.range.start.character, 7)
      h.equal(definition(5, 9), nil, 'definition on an unknown name should be nil')
      stop(client_id)
    end)
  end)

  h.it('resolves hover and definition across an import', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export const PI: number = 3.14159;',
        'export fn area(r: number): number { return PI * r * r; }',
        'export default fn version(): string { return "1.0"; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import version from "./lib/geometry.tdm";',
        'import { area, PI } from "./lib/geometry.tdm";',
        'println(area(2) + PI);',
        'println(version());',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local imported_uri = vim.uri_from_fname(dir .. '/lib/geometry.tdm')
      local function hover(line, character)
        local response = client:request_sync('textDocument/hover', {
          textDocument = { uri = uri },
          position = { line = line, character = character },
        }, TIMEOUT, buf)
        h.ok(response ~= nil and response.err == nil, 'hover request failed: ' .. vim.inspect(response))
        return response.result
      end
      local function definition(line, character)
        local response = client:request_sync('textDocument/definition', {
          textDocument = { uri = uri },
          position = { line = line, character = character },
        }, TIMEOUT, buf)
        h.ok(response ~= nil and response.err == nil, 'definition request failed: ' .. vim.inspect(response))
        return response.result
      end
      local area_hover = hover(2, 9)
      h.ok(area_hover ~= nil, 'hover on the imported function returned nil')
      h.contains(area_hover.contents.value, 'fn area(r: number): number')
      h.contains(area_hover.contents.value, 'from `./lib/geometry.tdm`')
      local pi_hover = hover(2, 18)
      h.ok(pi_hover ~= nil, 'hover on the imported constant returned nil')
      h.contains(pi_hover.contents.value, 'const PI: number = 3.14159;')
      local version_hover = hover(3, 9)
      h.ok(version_hover ~= nil, 'hover on the default import returned nil')
      h.contains(version_hover.contents.value, 'fn version(): string')
      local area_definition = definition(2, 9)
      h.ok(area_definition ~= nil, 'definition on the imported function returned nil')
      h.equal(area_definition.uri, imported_uri)
      h.equal(area_definition.range.start.line, 1)
      h.equal(area_definition.range.start.character, 10)
      local version_definition = definition(3, 9)
      h.ok(version_definition ~= nil, 'definition on the default import returned nil')
      h.equal(version_definition.uri, imported_uri)
      h.equal(version_definition.range.start.line, 2)
      h.equal(version_definition.range.start.character, 18)
      stop(client_id)
    end)
  end)

  h.it('advertises references and document symbols', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.referencesProvider ~= nil
          and client.server_capabilities.documentSymbolProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise referencesProvider and documentSymbolProvider')
      stop(client_id)
    end)
  end)

  h.it('answers references for a local binding', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number {',
        '  const total = a + b;',
        '  return total;',
        '}',
        'const value = add(1, 2);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local function references(line, character, include)
        local response = client:request_sync('textDocument/references', {
          textDocument = { uri = uri },
          position = { line = line, character = character },
          context = { includeDeclaration = include },
        }, TIMEOUT, buf)
        h.ok(response ~= nil and response.err == nil, 'references request failed: ' .. vim.inspect(response))
        return response.result
      end
      local with_decl = references(2, 9, true)
      h.equal(#with_decl, 2, 'expected declaration and use, got ' .. vim.inspect(with_decl))
      h.equal(with_decl[1].uri, uri)
      h.equal(with_decl[1].range.start.line, 1)
      h.equal(with_decl[1].range.start.character, 8)
      h.equal(with_decl[2].range.start.line, 2)
      h.equal(with_decl[2].range.start.character, 9)
      local uses = references(2, 9, false)
      h.equal(#uses, 1, 'expected only the use, got ' .. vim.inspect(uses))
      h.equal(uses[1].range.start.line, 2)
      stop(client_id)
    end)
  end)

  h.it('answers references for a function parameter', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number {',
        '  const total = a + b;',
        '  return total;',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/references', {
        textDocument = { uri = uri },
        position = { line = 1, character = 16 },
        context = { includeDeclaration = true },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'references request failed: ' .. vim.inspect(response))
      local refs = response.result
      h.equal(#refs, 2, 'expected declaration and use, got ' .. vim.inspect(refs))
      h.equal(refs[1].range.start.line, 0)
      h.equal(refs[1].range.start.character, 7)
      h.equal(refs[2].range.start.line, 1)
      h.equal(refs[2].range.start.character, 16)
      stop(client_id)
    end)
  end)

  h.it('answers references across an import', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export const PI: number = 3.14159;',
        'export fn area(r: number): number { return PI * r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area, PI } from "./lib/geometry.tdm";',
        'println(area(2) + PI);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local imported_uri = vim.uri_from_fname(dir .. '/lib/geometry.tdm')
      local function references(line, character, include)
        local response = client:request_sync('textDocument/references', {
          textDocument = { uri = uri },
          position = { line = line, character = character },
          context = { includeDeclaration = include },
        }, TIMEOUT, buf)
        h.ok(response ~= nil and response.err == nil, 'references request failed: ' .. vim.inspect(response))
        return response.result
      end
      local area_refs = references(1, 8, true)
      h.equal(#area_refs, 3, 'expected current import, current use and imported declaration, got ' .. vim.inspect(area_refs))
      h.equal(area_refs[1].uri, uri)
      h.equal(area_refs[1].range.start.line, 0)
      h.equal(area_refs[1].range.start.character, 9)
      h.equal(area_refs[2].uri, uri)
      h.equal(area_refs[2].range.start.line, 1)
      h.equal(area_refs[2].range.start.character, 8)
      h.equal(area_refs[3].uri, imported_uri)
      h.equal(area_refs[3].range.start.line, 1)
      h.equal(area_refs[3].range.start.character, 10)
      local pi_refs = references(1, 18, true)
      h.equal(#pi_refs, 4, 'expected current import, current use, imported declaration and use, got ' .. vim.inspect(pi_refs))
      h.equal(pi_refs[1].range.start.line, 0)
      h.equal(pi_refs[1].range.start.character, 15)
      h.equal(pi_refs[2].range.start.line, 1)
      h.equal(pi_refs[2].range.start.character, 18)
      h.equal(pi_refs[3].uri, imported_uri)
      h.equal(pi_refs[3].range.start.line, 0)
      h.equal(pi_refs[3].range.start.character, 13)
      h.equal(pi_refs[4].uri, imported_uri)
      h.equal(pi_refs[4].range.start.line, 1)
      h.equal(pi_refs[4].range.start.character, 43)
      local area_uses = references(1, 8, false)
      h.equal(#area_uses, 2, 'expected current import and use, got ' .. vim.inspect(area_uses))
      stop(client_id)
    end)
  end)

  h.it('returns nil for references on an unknown name', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void {',
        '  println(missing);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/references', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 1, character = 10 },
        context = { includeDeclaration = true },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'references request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('lists document symbols with their kinds', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number {',
        '  const total = a + b;',
        '  return total;',
        '}',
        'class Vec {',
        '  x: number;',
        '}',
        'interface Shape {',
        '  area(): number;',
        '}',
        'enum Color {',
        '  Red,',
        '}',
        'type Point = { x: number, y: number };',
        'extern fn puts(s: string): void;',
        'const PI: number = 3.14;',
        'let count: number = 0;',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/documentSymbol', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentSymbol request failed: ' .. vim.inspect(response))
      local symbols = response.result
      h.equal(#symbols, 8, 'expected eight top-level symbols, got ' .. vim.inspect(symbols))
      local by_name = {}
      for _, symbol in ipairs(symbols) do
        by_name[symbol.name] = symbol
      end
      h.equal(by_name.add.kind, 12)
      h.equal(by_name.Vec.kind, 5)
      h.equal(by_name.Shape.kind, 11)
      h.equal(by_name.Color.kind, 10)
      h.equal(by_name.Point.kind, 26)
      h.equal(by_name.puts.kind, 12)
      h.equal(by_name.PI.kind, 14)
      h.equal(by_name.count.kind, 13)
      stop(client_id)
    end)
  end)

  h.it('reports document symbol ranges and selection ranges', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number): number {',
        '  return a;',
        '}',
        'class Vec {',
        '  x: number;',
        '}',
        'const PI: number = 3.14;',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/documentSymbol', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentSymbol request failed: ' .. vim.inspect(response))
      local by_name = {}
      for _, symbol in ipairs(response.result) do
        by_name[symbol.name] = symbol
      end
      local add = by_name.add
      h.equal(add.range.start.line, 0)
      h.equal(add.range['end'].line, 2)
      h.equal(add.selectionRange.start.line, 0)
      h.equal(add.selectionRange.start.character, 3)
      h.equal(add.selectionRange['end'].character, 6)
      local vec = by_name.Vec
      h.equal(vec.range.start.line, 3)
      h.equal(vec.range['end'].line, 5)
      h.equal(vec.selectionRange.start.line, 3)
      h.equal(vec.selectionRange.start.character, 6)
      local pi = by_name.PI
      h.equal(pi.range.start.line, 6)
      h.equal(pi.selectionRange.start.character, 6)
      stop(client_id)
    end)
  end)

  h.it('includes function parameters as document symbol children', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number {',
        '  return a + b;',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/documentSymbol', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentSymbol request failed: ' .. vim.inspect(response))
      h.equal(#response.result, 1)
      local add = response.result[1]
      h.equal(add.name, 'add')
      h.ok(add.children ~= nil, 'expected function children')
      h.equal(#add.children, 2)
      h.equal(add.children[1].name, 'a')
      h.equal(add.children[1].kind, 13)
      h.equal(add.children[1].selectionRange.start.line, 0)
      h.equal(add.children[1].selectionRange.start.character, 7)
      h.equal(add.children[2].name, 'b')
      h.equal(add.children[2].selectionRange.start.character, 18)
      stop(client_id)
    end)
  end)

  h.it('returns nil for document symbols of a missing file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/documentSymbol', {
        textDocument = { uri = vim.uri_from_fname(dir .. '/missing.tdm') },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentSymbol request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('returns an empty list for document symbols of an empty file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/empty.tdm', { '' })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/documentSymbol', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentSymbol request failed: ' .. vim.inspect(response))
      h.equal(#response.result, 0)
      stop(client_id)
    end)
  end)

  h.it('advertises signature help', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.signatureHelpProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise signatureHelpProvider')
      stop(client_id)
    end)
  end)

  h.it('answers signature help for a local function call', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number {',
        '  return a + b;',
        '}',
        'const value = add(1, 2);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local function signature(line, character)
        local response = client:request_sync('textDocument/signatureHelp', {
          textDocument = { uri = uri },
          position = { line = line, character = character },
        }, TIMEOUT, buf)
        h.ok(response ~= nil and response.err == nil, 'signatureHelp request failed: ' .. vim.inspect(response))
        return response.result
      end
      local first = signature(3, 18)
      h.ok(first ~= nil, 'signature help returned nil')
      h.equal(#first.signatures, 1)
      h.equal(first.signatures[1].label, 'fn add(a: number, b: number): number')
      h.equal(#first.signatures[1].parameters, 2)
      h.equal(first.signatures[1].parameters[1].label, 'a: number')
      h.equal(first.signatures[1].parameters[2].label, 'b: number')
      h.equal(first.activeSignature, 0)
      h.equal(first.activeParameter, 0)
      local second = signature(3, 21)
      h.ok(second ~= nil, 'signature help returned nil on the second argument')
      h.equal(second.activeParameter, 1)
      stop(client_id)
    end)
  end)

  h.it('answers signature help for the innermost nested call', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn inner(x: number, y: number): number { return x + y; }',
        'fn outer(a: number, b: number): number { return a + b; }',
        'const value = outer(inner(1, 2), 3);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local function signature(line, character)
        local response = client:request_sync('textDocument/signatureHelp', {
          textDocument = { uri = uri },
          position = { line = line, character = character },
        }, TIMEOUT, buf)
        h.ok(response ~= nil and response.err == nil, 'signatureHelp request failed: ' .. vim.inspect(response))
        return response.result
      end
      local inner = signature(2, 29)
      h.ok(inner ~= nil, 'signature help returned nil for the inner call')
      h.equal(inner.signatures[1].label, 'fn inner(x: number, y: number): number')
      h.equal(inner.activeParameter, 1)
      local outer = signature(2, 33)
      h.ok(outer ~= nil, 'signature help returned nil for the outer call')
      h.equal(outer.signatures[1].label, 'fn outer(a: number, b: number): number')
      h.equal(outer.activeParameter, 1)
      stop(client_id)
    end)
  end)

  h.it('answers signature help for an imported function', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number, scale: number): number { return r * scale; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area } from "./lib/geometry.tdm";',
        'println(area(2, 3));',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/signatureHelp', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 1, character = 16 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'signatureHelp request failed: ' .. vim.inspect(response))
      local help = response.result
      h.ok(help ~= nil, 'signature help returned nil for the imported function')
      h.equal(help.signatures[1].label, 'fn area(r: number, scale: number): number')
      h.equal(help.signatures[1].parameters[1].label, 'r: number')
      h.equal(help.signatures[1].parameters[2].label, 'scale: number')
      h.equal(help.activeParameter, 1)
      stop(client_id)
    end)
  end)

  h.it('answers signature help for an extern function', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'extern fn puts(s: string): void;',
        'fn main(): void {',
        '  puts("hi");',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/signatureHelp', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 2, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'signatureHelp request failed: ' .. vim.inspect(response))
      local help = response.result
      h.ok(help ~= nil, 'signature help returned nil for the extern function')
      h.equal(help.signatures[1].label, 'extern fn puts(s: string): void')
      h.equal(help.signatures[1].parameters[1].label, 's: string')
      h.equal(help.activeParameter, 0)
      stop(client_id)
    end)
  end)

  h.it('returns nil for signature help outside a call', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number { return a + b; }',
        'const value = add(1, 2);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/signatureHelp', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 1, character = 14 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'signatureHelp request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('returns nil for signature help on an unknown callee', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void {',
        '  missing(1);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/signatureHelp', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 1, character = 10 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'signatureHelp request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('returns nil for signature help on a non-function callee', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'const value = 1;',
        'fn main(): void {',
        '  value(1);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/signatureHelp', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 2, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'signatureHelp request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('answers signature help for a function with no parameters', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn greet(): void {',
        '  return;',
        '}',
        'fn main(): void {',
        '  greet();',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/signatureHelp', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 4, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'signatureHelp request failed: ' .. vim.inspect(response))
      local help = response.result
      h.ok(help ~= nil, 'signature help returned nil for a no-argument call')
      h.equal(help.signatures[1].label, 'fn greet(): void')
      h.equal(#help.signatures[1].parameters, 0)
      h.equal(help.activeParameter, 0)
      stop(client_id)
    end)
  end)

  h.it('returns nil for signature help after the call closes', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number { return a + b; }',
        'const value = add(1, 2);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/signatureHelp', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 1, character = 23 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'signatureHelp request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('advertises inlay hints', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.inlayHintProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise inlayHintProvider')
      stop(client_id)
    end)
  end)

  h.it('returns parameter name inlay hints for a local call', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number { return a + b; }',
        'const value = add(1, 2);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/inlayHint', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        range = { start = { line = 0, character = 0 }, ['end'] = { line = 100, character = 0 } },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'inlayHint request failed: ' .. vim.inspect(response))
      local hints = response.result
      h.equal(#hints, 2, 'expected two parameter hints, got ' .. vim.inspect(hints))
      h.equal(hints[1].position.line, 1)
      h.equal(hints[1].position.character, 18)
      h.equal(hints[1].label, 'a:')
      h.equal(hints[1].kind, 2)
      h.equal(hints[2].position.line, 1)
      h.equal(hints[2].position.character, 21)
      h.equal(hints[2].label, 'b:')
      h.equal(hints[2].kind, 2)
      stop(client_id)
    end)
  end)

  h.it('skips an inlay hint when the argument is already the parameter name', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number { return a + b; }',
        'const a = 1;',
        'const value = add(a, 2);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/inlayHint', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        range = { start = { line = 0, character = 0 }, ['end'] = { line = 100, character = 0 } },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'inlayHint request failed: ' .. vim.inspect(response))
      local hints = response.result
      h.equal(#hints, 1, 'expected only the second parameter hint, got ' .. vim.inspect(hints))
      h.equal(hints[1].position.line, 2)
      h.equal(hints[1].position.character, 21)
      h.equal(hints[1].label, 'b:')
      stop(client_id)
    end)
  end)

  h.it('returns inlay hints for nested calls', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn inner(x: number, y: number): number { return x + y; }',
        'fn outer(a: number, b: number): number { return a + b; }',
        'const value = outer(inner(1, 2), 3);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/inlayHint', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        range = { start = { line = 0, character = 0 }, ['end'] = { line = 100, character = 0 } },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'inlayHint request failed: ' .. vim.inspect(response))
      local hints = response.result
      h.equal(#hints, 4, 'expected four parameter hints, got ' .. vim.inspect(hints))
      h.equal(hints[1].position.character, 20)
      h.equal(hints[1].label, 'a:')
      h.equal(hints[2].position.character, 26)
      h.equal(hints[2].label, 'x:')
      h.equal(hints[3].position.character, 29)
      h.equal(hints[3].label, 'y:')
      h.equal(hints[4].position.character, 33)
      h.equal(hints[4].label, 'b:')
      stop(client_id)
    end)
  end)

  h.it('returns inlay hints for an imported function', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number, scale: number): number { return r * scale; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area } from "./lib/geometry.tdm";',
        'println(area(2, 3));',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/inlayHint', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        range = { start = { line = 0, character = 0 }, ['end'] = { line = 100, character = 0 } },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'inlayHint request failed: ' .. vim.inspect(response))
      local hints = response.result
      h.equal(#hints, 2, 'expected two parameter hints, got ' .. vim.inspect(hints))
      h.equal(hints[1].position.line, 1)
      h.equal(hints[1].position.character, 13)
      h.equal(hints[1].label, 'r:')
      h.equal(hints[2].position.line, 1)
      h.equal(hints[2].position.character, 16)
      h.equal(hints[2].label, 'scale:')
      stop(client_id)
    end)
  end)

  h.it('returns inlay hints for an extern function', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'extern fn puts(s: string): void;',
        'fn main(): void {',
        '  puts("hi");',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/inlayHint', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        range = { start = { line = 0, character = 0 }, ['end'] = { line = 100, character = 0 } },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'inlayHint request failed: ' .. vim.inspect(response))
      local hints = response.result
      h.equal(#hints, 1, 'expected one parameter hint, got ' .. vim.inspect(hints))
      h.equal(hints[1].position.line, 2)
      h.equal(hints[1].position.character, 7)
      h.equal(hints[1].label, 's:')
      stop(client_id)
    end)
  end)

  h.it('does not add inlay hints to function declarations', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number { return a + b; }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/inlayHint', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        range = { start = { line = 0, character = 0 }, ['end'] = { line = 100, character = 0 } },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'inlayHint request failed: ' .. vim.inspect(response))
      h.equal(#response.result, 0, 'expected no hints in a declaration, got ' .. vim.inspect(response.result))
      stop(client_id)
    end)
  end)

  h.it('returns no inlay hints for an unknown callee', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void {',
        '  missing(1);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/inlayHint', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        range = { start = { line = 0, character = 0 }, ['end'] = { line = 100, character = 0 } },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'inlayHint request failed: ' .. vim.inspect(response))
      h.equal(#response.result, 0, 'expected no hints for an unknown callee, got ' .. vim.inspect(response.result))
      stop(client_id)
    end)
  end)

  h.it('filters inlay hints by the requested range', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number { return a + b; }',
        'const value = add(1, 2);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/inlayHint', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        range = { start = { line = 1, character = 20 }, ['end'] = { line = 1, character = 23 } },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'inlayHint request failed: ' .. vim.inspect(response))
      local hints = response.result
      h.equal(#hints, 1, 'expected only the hint in range, got ' .. vim.inspect(hints))
      h.equal(hints[1].position.character, 21)
      h.equal(hints[1].label, 'b:')
      stop(client_id)
    end)
  end)

  h.it('returns no inlay hints for a non-function callee', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'const value = 1;',
        'fn main(): void {',
        '  value(1);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/inlayHint', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        range = { start = { line = 0, character = 0 }, ['end'] = { line = 100, character = 0 } },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'inlayHint request failed: ' .. vim.inspect(response))
      h.equal(#response.result, 0, 'expected no hints for a non-function callee, got ' .. vim.inspect(response.result))
      stop(client_id)
    end)
  end)

  h.it('advertises rename', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.renameProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise renameProvider')
      stop(client_id)
    end)
  end)

  h.it('prepares a rename for a local binding', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number { return a + b; }',
        'const value = add(1, 2);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/prepareRename', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 1, character = 6 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'prepareRename request failed: ' .. vim.inspect(response))
      local prepared = response.result
      h.ok(prepared ~= nil, 'prepareRename returned nil')
      h.equal(prepared.placeholder, 'value')
      h.equal(prepared.range.start.line, 1)
      h.equal(prepared.range.start.character, 6)
      h.equal(prepared.range['end'].character, 11)
      stop(client_id)
    end)
  end)

  h.it('returns nil from prepareRename for an unknown name', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void { println(missing); }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/prepareRename', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 26 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'prepareRename request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('renames a local binding and its uses', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number { return a + b; }',
        'const value = add(1, 2);',
        'println(value);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/rename', {
        textDocument = { uri = uri },
        position = { line = 1, character = 6 },
        newName = 'total',
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'rename request failed: ' .. vim.inspect(response))
      local changes = response.result.changes
      h.ok(changes ~= nil, 'expected a changes workspace edit')
      local edits = changes[uri]
      h.equal(#edits, 2, 'expected declaration and use edits, got ' .. vim.inspect(edits))
      h.equal(edits[1].range.start.line, 1)
      h.equal(edits[1].range.start.character, 6)
      h.equal(edits[1].range['end'].character, 11)
      h.equal(edits[1].newText, 'total')
      h.equal(edits[2].range.start.line, 2)
      h.equal(edits[2].range.start.character, 8)
      h.equal(edits[2].range['end'].character, 13)
      h.equal(edits[2].newText, 'total')
      stop(client_id)
    end)
  end)

  h.it('renames a function parameter and its uses', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number {',
        '  return a + b;',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/rename', {
        textDocument = { uri = uri },
        position = { line = 1, character = 9 },
        newName = 'left',
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'rename request failed: ' .. vim.inspect(response))
      local edits = response.result.changes[uri]
      h.equal(#edits, 2, 'expected declaration and use edits, got ' .. vim.inspect(edits))
      h.equal(edits[1].range.start.line, 0)
      h.equal(edits[1].range.start.character, 7)
      h.equal(edits[1].range['end'].character, 8)
      h.equal(edits[1].newText, 'left')
      h.equal(edits[2].range.start.line, 1)
      h.equal(edits[2].range.start.character, 9)
      h.equal(edits[2].range['end'].character, 10)
      h.equal(edits[2].newText, 'left')
      stop(client_id)
    end)
  end)

  h.it('renames an imported function in both files', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area } from "./lib/geometry.tdm";',
        'println(area(2));',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local imported_uri = vim.uri_from_fname(dir .. '/lib/geometry.tdm')
      local response = client:request_sync('textDocument/rename', {
        textDocument = { uri = uri },
        position = { line = 1, character = 8 },
        newName = 'surface',
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'rename request failed: ' .. vim.inspect(response))
      local changes = response.result.changes
      local app_edits = changes[uri]
      h.equal(#app_edits, 2, 'expected import and use edits, got ' .. vim.inspect(app_edits))
      h.equal(app_edits[1].range.start.line, 0)
      h.equal(app_edits[1].range.start.character, 9)
      h.equal(app_edits[1].range['end'].character, 13)
      h.equal(app_edits[1].newText, 'surface')
      h.equal(app_edits[2].range.start.line, 1)
      h.equal(app_edits[2].range.start.character, 8)
      h.equal(app_edits[2].range['end'].character, 12)
      local lib_edits = changes[imported_uri]
      h.equal(#lib_edits, 1, 'expected the imported declaration edit, got ' .. vim.inspect(lib_edits))
      h.equal(lib_edits[1].range.start.line, 0)
      h.equal(lib_edits[1].range.start.character, 10)
      h.equal(lib_edits[1].range['end'].character, 14)
      h.equal(lib_edits[1].newText, 'surface')
      stop(client_id)
    end)
  end)

  h.it('renames an imported alias only in the current file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area as shape } from "./lib/geometry.tdm";',
        'println(shape(2));',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local imported_uri = vim.uri_from_fname(dir .. '/lib/geometry.tdm')
      local response = client:request_sync('textDocument/rename', {
        textDocument = { uri = uri },
        position = { line = 1, character = 8 },
        newName = 'form',
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'rename request failed: ' .. vim.inspect(response))
      local changes = response.result.changes
      local app_edits = changes[uri]
      h.equal(#app_edits, 2, 'expected alias and use edits, got ' .. vim.inspect(app_edits))
      h.equal(app_edits[1].range.start.line, 0)
      h.equal(app_edits[1].range.start.character, 17)
      h.equal(app_edits[1].range['end'].character, 22)
      h.equal(app_edits[1].newText, 'form')
      h.equal(app_edits[2].range.start.line, 1)
      h.equal(app_edits[2].range.start.character, 8)
      h.equal(app_edits[2].range['end'].character, 13)
      h.equal(changes[imported_uri], nil, 'expected no edits in the imported file')
      stop(client_id)
    end)
  end)

  h.it('renames a default import only in the current file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/version.tdm', {
        'export default fn version(): string { return "1"; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import version from "./lib/version.tdm";',
        'println(version());',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local imported_uri = vim.uri_from_fname(dir .. '/lib/version.tdm')
      local response = client:request_sync('textDocument/rename', {
        textDocument = { uri = uri },
        position = { line = 1, character = 8 },
        newName = 'release',
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'rename request failed: ' .. vim.inspect(response))
      local changes = response.result.changes
      local app_edits = changes[uri]
      h.equal(#app_edits, 2, 'expected import and use edits, got ' .. vim.inspect(app_edits))
      h.equal(app_edits[1].range.start.line, 0)
      h.equal(app_edits[1].range.start.character, 7)
      h.equal(app_edits[1].range['end'].character, 14)
      h.equal(app_edits[1].newText, 'release')
      h.equal(app_edits[2].range.start.line, 1)
      h.equal(app_edits[2].range.start.character, 8)
      h.equal(app_edits[2].range['end'].character, 15)
      h.equal(changes[imported_uri], nil, 'expected no edits in the imported file')
      stop(client_id)
    end)
  end)

  h.it('rejects an invalid new name', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'const value = 1;',
        'println(value);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/rename', {
        textDocument = { uri = uri },
        position = { line = 0, character = 6 },
        newName = '1bad',
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'rename request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('returns no edit when renaming an unknown name', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'println(missing);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/rename', {
        textDocument = { uri = uri },
        position = { line = 0, character = 8 },
        newName = 'renamed',
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'rename request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('advertises document highlights', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.documentHighlightProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise documentHighlightProvider')
      stop(client_id)
    end)
  end)

  h.it('highlights a local binding and its uses', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number { return a + b; }',
        'const value = add(1, 2);',
        'println(value);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentHighlight', {
        textDocument = { uri = uri },
        position = { line = 1, character = 6 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentHighlight request failed: ' .. vim.inspect(response))
      local highlights = response.result
      h.equal(#highlights, 2, 'expected declaration and use highlights, got ' .. vim.inspect(highlights))
      h.equal(highlights[1].range.start.line, 1)
      h.equal(highlights[1].range.start.character, 6)
      h.equal(highlights[1].range['end'].character, 11)
      h.equal(highlights[1].kind, 3)
      h.equal(highlights[2].range.start.line, 2)
      h.equal(highlights[2].range.start.character, 8)
      h.equal(highlights[2].range['end'].character, 13)
      h.equal(highlights[2].kind, 2)
      stop(client_id)
    end)
  end)

  h.it('highlights a function parameter and its uses', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number {',
        '  return a + b;',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentHighlight', {
        textDocument = { uri = uri },
        position = { line = 1, character = 9 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentHighlight request failed: ' .. vim.inspect(response))
      local highlights = response.result
      h.equal(#highlights, 2, 'expected declaration and use highlights, got ' .. vim.inspect(highlights))
      h.equal(highlights[1].range.start.line, 0)
      h.equal(highlights[1].range.start.character, 7)
      h.equal(highlights[1].range['end'].character, 8)
      h.equal(highlights[1].kind, 3)
      h.equal(highlights[2].range.start.line, 1)
      h.equal(highlights[2].range.start.character, 9)
      h.equal(highlights[2].range['end'].character, 10)
      h.equal(highlights[2].kind, 2)
      stop(client_id)
    end)
  end)

  h.it('highlights an imported function in the current file only', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area } from "./lib/geometry.tdm";',
        'println(area(2));',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentHighlight', {
        textDocument = { uri = uri },
        position = { line = 1, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentHighlight request failed: ' .. vim.inspect(response))
      local highlights = response.result
      h.equal(#highlights, 2, 'expected import and use highlights, got ' .. vim.inspect(highlights))
      h.equal(highlights[1].range.start.line, 0)
      h.equal(highlights[1].range.start.character, 9)
      h.equal(highlights[1].range['end'].character, 13)
      h.equal(highlights[1].kind, 3)
      h.equal(highlights[2].range.start.line, 1)
      h.equal(highlights[2].range.start.character, 8)
      h.equal(highlights[2].range['end'].character, 12)
      h.equal(highlights[2].kind, 2)
      stop(client_id)
    end)
  end)

  h.it('highlights an imported alias and its uses without the original name', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area as shape } from "./lib/geometry.tdm";',
        'println(shape(2));',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentHighlight', {
        textDocument = { uri = uri },
        position = { line = 1, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentHighlight request failed: ' .. vim.inspect(response))
      local highlights = response.result
      h.equal(#highlights, 2, 'expected alias and use highlights, got ' .. vim.inspect(highlights))
      h.equal(highlights[1].range.start.line, 0)
      h.equal(highlights[1].range.start.character, 17)
      h.equal(highlights[1].range['end'].character, 22)
      h.equal(highlights[1].kind, 3)
      h.equal(highlights[2].range.start.line, 1)
      h.equal(highlights[2].range.start.character, 8)
      h.equal(highlights[2].range['end'].character, 13)
      h.equal(highlights[2].kind, 2)
      stop(client_id)
    end)
  end)

  h.it('returns nil for document highlights on an unknown name', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'println(missing);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentHighlight', {
        textDocument = { uri = uri },
        position = { line = 0, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentHighlight request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('highlights the declaration when the cursor is on a use', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'const value = 1;',
        'println(value);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentHighlight', {
        textDocument = { uri = uri },
        position = { line = 1, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentHighlight request failed: ' .. vim.inspect(response))
      local highlights = response.result
      h.equal(#highlights, 2, 'expected declaration and use highlights, got ' .. vim.inspect(highlights))
      h.equal(highlights[1].range.start.line, 0)
      h.equal(highlights[1].range.start.character, 6)
      h.equal(highlights[1].kind, 3)
      h.equal(highlights[2].range.start.line, 1)
      h.equal(highlights[2].range.start.character, 8)
      h.equal(highlights[2].kind, 2)
      stop(client_id)
    end)
  end)

  h.it('highlights a function declaration and its call', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number { return a + b; }',
        'const total = add(1, 2);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentHighlight', {
        textDocument = { uri = uri },
        position = { line = 0, character = 3 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentHighlight request failed: ' .. vim.inspect(response))
      local highlights = response.result
      h.equal(#highlights, 2, 'expected declaration and call highlights, got ' .. vim.inspect(highlights))
      h.equal(highlights[1].range.start.line, 0)
      h.equal(highlights[1].range.start.character, 3)
      h.equal(highlights[1].range['end'].character, 6)
      h.equal(highlights[1].kind, 3)
      h.equal(highlights[2].range.start.line, 1)
      h.equal(highlights[2].range.start.character, 14)
      h.equal(highlights[2].range['end'].character, 17)
      h.equal(highlights[2].kind, 2)
      stop(client_id)
    end)
  end)

  h.it('returns nil for document highlights on a namespace import', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import * as geo from "./lib/geometry.tdm";',
        'println(geo);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentHighlight', {
        textDocument = { uri = uri },
        position = { line = 1, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentHighlight request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('advertises completion', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.completionProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise completionProvider')
      stop(client_id)
    end)
  end)

  h.it('completes declarations in the current file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number { return a + b; }',
        'const value = add(1, 2);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 0, character = 39 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local result = response.result
      h.equal(result.isIncomplete, false)
      local add = completion_item(result.items, 'add')
      h.ok(add ~= nil, 'expected add in completion items')
      h.equal(add.kind, 3)
      h.contains(add.detail, 'fn add')
      local value = completion_item(result.items, 'value')
      h.ok(value ~= nil, 'expected value in completion items')
      h.equal(value.kind, 21)
      local a = completion_item(result.items, 'a')
      h.ok(a ~= nil, 'expected parameter a in completion items')
      h.equal(a.kind, 6)
      stop(client_id)
    end)
  end)

  h.it('completes imported bindings', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      helpers.write(dir .. '/lib/version.tdm', {
        'export default fn version(): string { return "1"; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area as shape } from "./lib/geometry.tdm";',
        'import version from "./lib/version.tdm";',
        'println(shape(2));',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 2, character = 0 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      local shape = completion_item(items, 'shape')
      h.ok(shape ~= nil, 'expected the imported alias in completion items')
      h.equal(shape.kind, 3)
      h.contains(shape.detail, 'from ./lib/geometry.tdm')
      local version = completion_item(items, 'version')
      h.ok(version ~= nil, 'expected the default import in completion items')
      h.equal(version.kind, 3)
      h.contains(version.detail, 'from ./lib/version.tdm')
      h.equal(completion_item(items, 'area'), nil, 'expected only the local alias, not the imported name')
      stop(client_id)
    end)
  end)

  h.it('completes keywords', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', { '' })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 0, character = 0 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      local fn = completion_item(items, 'fn')
      h.ok(fn ~= nil, 'expected fn in completion items')
      h.equal(fn.kind, 14)
      h.equal(fn.detail, 'keyword')
      local const = completion_item(items, 'const')
      h.ok(const ~= nil, 'expected const in completion items')
      h.equal(const.kind, 14)
      local ret = completion_item(items, 'return')
      h.ok(ret ~= nil, 'expected return in completion items')
      h.equal(ret.kind, 14)
      stop(client_id)
    end)
  end)

  h.it('filters completion items by the prefix before the cursor', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'const value = 1;',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 0, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 1, 'expected only the matching declaration, got ' .. vim.inspect(items))
      h.equal(items[1].label, 'value')
      stop(client_id)
    end)
  end)

  h.it('prefers a scoped declaration when names collide', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn f(value: number): number { return value; }',
        'const value = 2;',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 0, character = 20 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local matches = {}
      for _, item in ipairs(response.result.items) do
        if item.label == 'value' then
          matches[#matches + 1] = item
        end
      end
      h.equal(#matches, 1, 'expected one value item, got ' .. vim.inspect(matches))
      h.equal(matches[1].kind, 6)
      stop(client_id)
    end)
  end)

  h.it('completes a namespace import as a module', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import * as geo from "./lib/geometry.tdm";',
        'println(geo);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 1, character = 0 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local geo = completion_item(response.result.items, 'geo')
      h.ok(geo ~= nil, 'expected the namespace import in completion items')
      h.equal(geo.kind, 9)
      h.contains(geo.detail, 'from ./lib/geometry.tdm')
      stop(client_id)
    end)
  end)

  h.it('completes an extern function', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'extern fn puts(s: string);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 0, character = 0 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local puts = completion_item(response.result.items, 'puts')
      h.ok(puts ~= nil, 'expected the extern function in completion items')
      h.equal(puts.kind, 3)
      h.contains(puts.detail, 'extern fn puts')
      stop(client_id)
    end)
  end)

  h.it('returns nil for completion in a missing file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_fname(dir .. '/missing.tdm') },
        position = { line = 0, character = 0 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('returns an empty list when no completion matches the prefix', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'const value = 1; // zz',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = uri },
        position = { line = 0, character = 22 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      h.equal(#response.result.items, 0)
      stop(client_id)
    end)
  end)

  h.it('advertises document links', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.documentLinkProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise documentLinkProvider')
      stop(client_id)
    end)
  end)

  h.it('links a named import to the imported file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area } from "./lib/geometry.tdm";',
        'println(area(2));',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentLink', {
        textDocument = { uri = uri },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentLink request failed: ' .. vim.inspect(response))
      local links = response.result
      h.equal(#links, 1, 'expected one import link, got ' .. vim.inspect(links))
      h.equal(links[1].range.start.line, 0)
      h.equal(links[1].range.start.character, 21)
      h.equal(links[1].range['end'].character, 41)
      h.equal(links[1].target, vim.uri_from_fname(dir .. '/lib/geometry.tdm'))
      h.contains(links[1].tooltip, './lib/geometry.tdm')
      stop(client_id)
    end)
  end)

  h.it('links every import statement in order', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      helpers.write(dir .. '/lib/version.tdm', {
        'export default fn version(): string { return "1"; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area } from "./lib/geometry.tdm";',
        'import version from "./lib/version.tdm";',
        'import * as geo from "./lib/geometry.tdm";',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentLink', {
        textDocument = { uri = uri },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentLink request failed: ' .. vim.inspect(response))
      local links = response.result
      h.equal(#links, 3, 'expected one link per import statement, got ' .. vim.inspect(links))
      h.equal(links[1].range.start.line, 0)
      h.equal(links[1].target, vim.uri_from_fname(dir .. '/lib/geometry.tdm'))
      h.equal(links[2].range.start.line, 1)
      h.equal(links[2].target, vim.uri_from_fname(dir .. '/lib/version.tdm'))
      h.equal(links[3].range.start.line, 2)
      h.equal(links[3].target, vim.uri_from_fname(dir .. '/lib/geometry.tdm'))
      stop(client_id)
    end)
  end)

  h.it('returns a link without a target for a missing import', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'import { x } from "./missing.tdm";',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentLink', {
        textDocument = { uri = uri },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentLink request failed: ' .. vim.inspect(response))
      local links = response.result
      h.equal(#links, 1, 'expected one link for the import, got ' .. vim.inspect(links))
      h.equal(links[1].range.start.character, 18)
      h.equal(links[1].range['end'].character, 33)
      h.equal(links[1].target, nil)
      h.contains(links[1].tooltip, './missing.tdm')
      stop(client_id)
    end)
  end)

  h.it('returns one link for several names imported from the same file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
        'export fn perimeter(r: number): number { return r * 2; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area, perimeter } from "./lib/geometry.tdm";',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentLink', {
        textDocument = { uri = uri },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentLink request failed: ' .. vim.inspect(response))
      h.equal(#response.result, 1, 'expected one link for the shared source, got ' .. vim.inspect(response.result))
      stop(client_id)
    end)
  end)

  h.it('returns an empty list for a file with no imports', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void {}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentLink', {
        textDocument = { uri = uri },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentLink request failed: ' .. vim.inspect(response))
      h.equal(#response.result, 0)
      stop(client_id)
    end)
  end)

  h.it('returns nil for document links of a missing file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/documentLink', {
        textDocument = { uri = vim.uri_from_fname(dir .. '/missing.tdm') },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentLink request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('links an import without the .tdm extension', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area } from "./lib/geometry";',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentLink', {
        textDocument = { uri = uri },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentLink request failed: ' .. vim.inspect(response))
      local links = response.result
      h.equal(#links, 1, 'expected one link for the import, got ' .. vim.inspect(links))
      h.equal(links[1].range.start.character, 21)
      h.equal(links[1].range['end'].character, 37)
      h.equal(links[1].target, vim.uri_from_fname(dir .. '/lib/geometry.tdm'))
      stop(client_id)
    end)
  end)

  h.it('links an import that resolves to a directory index', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/index.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area } from "./lib";',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentLink', {
        textDocument = { uri = uri },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentLink request failed: ' .. vim.inspect(response))
      local links = response.result
      h.equal(#links, 1, 'expected one link for the import, got ' .. vim.inspect(links))
      h.equal(links[1].range.start.character, 21)
      h.equal(links[1].range['end'].character, 28)
      h.equal(links[1].target, vim.uri_from_fname(dir .. '/lib/index.tdm'))
      stop(client_id)
    end)
  end)

  h.it('links a single-quoted import', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        "import { area } from './lib/geometry.tdm';",
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local uri = vim.uri_from_bufnr(buf)
      local response = client:request_sync('textDocument/documentLink', {
        textDocument = { uri = uri },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'documentLink request failed: ' .. vim.inspect(response))
      local links = response.result
      h.equal(#links, 1, 'expected one link for the import, got ' .. vim.inspect(links))
      h.equal(links[1].range.start.character, 21)
      h.equal(links[1].range['end'].character, 41)
      h.equal(links[1].target, vim.uri_from_fname(dir .. '/lib/geometry.tdm'))
      stop(client_id)
    end)
  end)
  h.it('advertises workspace symbols', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.workspaceSymbolProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise workspaceSymbolProvider')
      stop(client_id)
    end)
  end)

  h.it('lists the top-level symbols of every Tandem file in the workspace', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
        'export const PI: number = 3.14;',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { area } from "./lib/geometry.tdm";',
        'fn main(): void {',
        '  const local = area(2);',
        '  println(local);',
        '}',
        'class Vec { x: number; }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('workspace/symbol', { query = '' }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'workspace/symbol request failed: ' .. vim.inspect(response))
      local symbols = response.result
      local by_name = {}
      for _, symbol in ipairs(symbols) do
        by_name[symbol.name] = symbol
      end
      h.equal(#symbols, 4, 'expected the four top-level declarations, got ' .. vim.inspect(symbols))
      h.equal(by_name.main.kind, 12)
      h.equal(by_name.Vec.kind, 5)
      h.equal(by_name.area.kind, 12)
      h.equal(by_name.PI.kind, 14)
      h.equal(by_name.main.location.uri, vim.uri_from_fname(path))
      h.equal(by_name.area.location.uri, vim.uri_from_fname(dir .. '/lib/geometry.tdm'))
      h.ok(by_name['local'] == nil, 'a local declaration must not be a workspace symbol')
      stop(client_id)
    end)
  end)

  h.it('filters workspace symbols by the query', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(r: number): number { return r * r; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void { return; }',
        'class Vec { x: number; }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('workspace/symbol', { query = 'ar' }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'workspace/symbol request failed: ' .. vim.inspect(response))
      local names = {}
      for _, symbol in ipairs(response.result or {}) do
        names[#names + 1] = symbol.name
      end
      h.equal(#names, 1, 'expected only the matching symbol, got ' .. vim.inspect(names))
      h.equal(names[1], 'area')
      local case_insensitive = client:request_sync('workspace/symbol', { query = 'VEC' }, TIMEOUT, buf)
      h.ok(case_insensitive ~= nil and case_insensitive.err == nil, 'workspace/symbol request failed: ' .. vim.inspect(case_insensitive))
      h.equal(#(case_insensitive.result or {}), 1, 'expected the query to ignore case, got ' .. vim.inspect(case_insensitive.result))
      h.equal(case_insensitive.result[1].name, 'Vec')
      stop(client_id)
    end)
  end)

  h.it('returns nothing for a workspace symbol query that matches no declaration', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void { return; }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('workspace/symbol', { query = 'zzzz' }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'workspace/symbol request failed: ' .. vim.inspect(response))
      h.equal(#(response.result or {}), 0, 'expected no symbols, got ' .. vim.inspect(response.result))
      stop(client_id)
    end)
  end)

  h.it('skips Tandem files under node_modules in the workspace symbol walk', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/node_modules/pkg/index.tdm', {
        'export fn hidden(): void { return; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void { return; }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('workspace/symbol', { query = '' }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'workspace/symbol request failed: ' .. vim.inspect(response))
      local names = {}
      for _, symbol in ipairs(response.result or {}) do
        names[#names + 1] = symbol.name
      end
      h.equal(#names, 1, 'expected only the workspace file, got ' .. vim.inspect(names))
      h.equal(names[1], 'main')
      stop(client_id)
    end)
  end)
  h.it('advertises completion triggered by a dot', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.completionProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise completionProvider')
      local triggers = client.server_capabilities.completionProvider.triggerCharacters or {}
      local has_dot = false
      for _, trigger in ipairs(triggers) do
        if trigger == '.' then
          has_dot = true
        end
      end
      h.ok(has_dot, 'tdm-lsp did not trigger completion on a dot: ' .. vim.inspect(triggers))
      stop(client_id)
    end)
  end)

  h.it('completes the fields and methods of a class after a dot', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'class Vec {',
        '  x: number;',
        '  y: number;',
        '  add(o: Vec): Vec { return this; }',
        '}',
        'fn main(): void {',
        '  const v: Vec = new Vec();',
        '  v.',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 7, character = 4 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 3, 'expected the three members, got ' .. vim.inspect(items))
      local x = completion_item(items, 'x')
      h.ok(x ~= nil, 'expected the field x')
      h.equal(x.kind, 5)
      h.equal(completion_item(items, 'y').kind, 5)
      local add = completion_item(items, 'add')
      h.ok(add ~= nil, 'expected the method add')
      h.equal(add.kind, 2)
      stop(client_id)
    end)
  end)

  h.it('completes the members of an interface parameter after a dot', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'interface Shape {',
        '  area(): number;',
        '  label: string;',
        '}',
        'fn show(s: Shape): void {',
        '  s.',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 5, character = 4 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 2, 'expected the two members, got ' .. vim.inspect(items))
      h.equal(completion_item(items, 'area').kind, 2)
      h.equal(completion_item(items, 'label').kind, 5)
      stop(client_id)
    end)
  end)

  h.it('filters member completions by the prefix after the dot', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'class Vec {',
        '  x: number;',
        '  add(o: Vec): Vec { return this; }',
        '}',
        'fn main(): void {',
        '  const v: Vec = new Vec();',
        '  v.a',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 6, character = 5 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 1, 'expected only the matching member, got ' .. vim.inspect(items))
      h.equal(items[1].label, 'add')
      stop(client_id)
    end)
  end)

  h.it('completes the members of an imported class after a dot', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export class Circle {',
        '  radius: number;',
        '  area(): number { return 0; }',
        '}',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Circle } from "./lib/geometry.tdm";',
        'fn main(): void {',
        '  const c: Circle = new Circle();',
        '  c.',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 3, character = 4 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 2, 'expected the two members, got ' .. vim.inspect(items))
      h.equal(completion_item(items, 'radius').kind, 5)
      h.equal(completion_item(items, 'area').kind, 2)
      stop(client_id)
    end)
  end)

  h.it('completes enum members after a dot', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'enum Color {',
        '  Red = 1,',
        '  Green,',
        '}',
        'fn main(): void {',
        '  const c: Color = Color.Red;',
        '  c.',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 6, character = 4 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 2, 'expected the two enum members, got ' .. vim.inspect(items))
      h.equal(completion_item(items, 'Red').kind, 20)
      h.equal(completion_item(items, 'Green').kind, 20)
      stop(client_id)
    end)
  end)
  h.it('advertises type definitions', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.typeDefinitionProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise typeDefinitionProvider')
      stop(client_id)
    end)
  end)

  h.it('jumps to the declaration of a local binding type', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'class Vec {',
        '  x: number;',
        '}',
        'fn main(): void {',
        '  const v: Vec = new Vec();',
        '  println(v);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/typeDefinition', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 4, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'typeDefinition request failed: ' .. vim.inspect(response))
      local location = response.result
      h.ok(location ~= nil, 'expected a type definition location')
      h.equal(location.uri, vim.uri_from_bufnr(buf))
      h.equal(location.range.start.line, 0)
      stop(client_id)
    end)
  end)

  h.it('jumps to the type a parameter is annotated with', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'interface Shape {',
        '  area(): number;',
        '}',
        'fn show(s: Shape): void {',
        '  println(s);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/typeDefinition', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 3, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'typeDefinition request failed: ' .. vim.inspect(response))
      local location = response.result
      h.ok(location ~= nil, 'expected a type definition location')
      h.equal(location.range.start.line, 0)
      stop(client_id)
    end)
  end)

  h.it('jumps to the type of a value built with new', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'class Vec {',
        '  x: number;',
        '}',
        'fn main(): void {',
        '  const v = new Vec();',
        '  println(v);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/typeDefinition', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 4, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'typeDefinition request failed: ' .. vim.inspect(response))
      local location = response.result
      h.ok(location ~= nil, 'expected a type definition location')
      h.equal(location.range.start.line, 0)
      stop(client_id)
    end)
  end)

  h.it('jumps to a type declared in an imported file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export class Circle {',
        '  radius: number;',
        '}',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Circle } from "./lib/geometry.tdm";',
        'fn main(): void {',
        '  const c: Circle = new Circle();',
        '  println(c);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/typeDefinition', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 2, character = 8 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'typeDefinition request failed: ' .. vim.inspect(response))
      local location = response.result
      h.ok(location ~= nil, 'expected a type definition location')
      h.equal(location.uri, vim.uri_from_fname(dir .. '/lib/geometry.tdm'))
      h.equal(location.range.start.line, 0)
      stop(client_id)
    end)
  end)

  h.it('returns nil for a type definition on an unknown name', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void {',
        '  println(missing);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/typeDefinition', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 1, character = 10 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'typeDefinition request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)
  h.it('advertises implementations', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.implementationProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise implementationProvider')
      stop(client_id)
    end)
  end)

  h.it('lists the classes that implement the interface under the cursor', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'interface Shape {',
        '  area(): number;',
        '}',
        'class Square implements Shape {',
        '  side: number;',
        '  area(): number { return 0; }',
        '}',
        'class Circle implements Shape {',
        '  radius: number;',
        '  area(): number { return 0; }',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/implementation', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 12 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'implementation request failed: ' .. vim.inspect(response))
      local locations = response.result
      h.ok(locations ~= nil, 'expected the implementing classes')
      h.equal(#locations, 2, 'expected two implementing classes, got ' .. vim.inspect(locations))
      local lines = {}
      for _, location in ipairs(locations) do
        lines[#lines + 1] = location.range.start.line
      end
      h.equal(lines[1], 3)
      h.equal(lines[2], 7)
      stop(client_id)
    end)
  end)

  h.it('lists each implementing class member for an interface member', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'interface Shape {',
        '  area(): number;',
        '}',
        'class Square implements Shape {',
        '  side: number;',
        '  area(): number { return 0; }',
        '}',
        'class Circle implements Shape {',
        '  radius: number;',
        '  area(): number { return 0; }',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/implementation', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 1, character = 3 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'implementation request failed: ' .. vim.inspect(response))
      local locations = response.result
      h.ok(locations ~= nil, 'expected the implementing members')
      h.equal(#locations, 2, 'expected two implementing members, got ' .. vim.inspect(locations))
      h.equal(locations[1].range.start.line, 5)
      h.equal(locations[2].range.start.line, 9)
      stop(client_id)
    end)
  end)

  h.it('returns nil for implementations of an interface nobody implements', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'interface Shape {',
        '  area(): number;',
        '}',
        'fn main(): void {}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/implementation', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 12 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'implementation request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

  h.it('returns nil for implementations outside an interface', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void {}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/implementation', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 4 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'implementation request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)
  h.it('refreshes an open document when a watched file changes', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = helpers.executable(
        dir .. '/fake-tandem',
        table.concat({
          '#!/bin/sh',
          'cmd="$1"',
          'file="$2"',
          'case "$cmd" in',
          '  check)',
          '    if grep -q BROKEN "$file"; then',
          '      printf "%s:1:1: Type error: broken\\n" "$file" >&2',
          '      exit 1',
          '    fi',
          '    exit 0',
          '    ;;',
          '  lint) exit 0 ;;',
          '  fmt) exit 0 ;;',
          'esac',
          'exit 0',
        }, '\n') .. '\n'
      )
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void {',
        '  return;',
        '}',
      })
      local buf, client_id = start(dir, path)
      h.equal(#vim.diagnostic.get(buf), 0, 'expected no diagnostics before the change')
      helpers.write(dir .. '/app.tdm', {
        'BROKEN',
      })
      vim.lsp.buf_notify(buf, 'workspace/didChangeWatchedFiles', {
        changes = { { uri = vim.uri_from_bufnr(buf), type = 2 } },
      })
      local arrived = helpers.wait_for(function()
        return #vim.diagnostic.get(buf) > 0
      end, TIMEOUT)
      h.ok(arrived, 'no diagnostics arrived after a watched file change')
      stop(client_id)
    end)
  end)
  h.it('registers a watcher for .tdm files when the client supports it', function()
    local function frame(body)
      return 'Content-Length: ' .. #body .. '\r\n\r\n' .. body
    end
    local input = frame('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"processId":null,"rootUri":null,"capabilities":{"workspace":{"didChangeWatchedFiles":{"dynamicRegistration":true}}}}}')
      .. frame('{"jsonrpc":"2.0","method":"initialized","params":{}}')
      .. frame('{"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}')
      .. frame('{"jsonrpc":"2.0","method":"exit","params":null}')
    local file = os.tmpname()
    local handle = io.open(file, 'w')
    handle:write(input)
    handle:close()
    local output = vim.fn.system(
      vim.fn.shellescape(NODE) .. ' ' .. vim.fn.shellescape(root .. '/bin/tdm-lsp.mjs') .. ' < ' .. vim.fn.shellescape(file)
    )
    os.remove(file)
    h.contains(output, 'client/registerCapability')
    h.contains(output, 'workspace/didChangeWatchedFiles')
    h.contains(output, '**/*.tdm')
  end)
  h.it('does not register a watcher when the client cannot receive one', function()
    local function frame(body)
      return 'Content-Length: ' .. #body .. '\r\n\r\n' .. body
    end
    local input = frame('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"processId":null,"rootUri":null,"capabilities":{}}}')
      .. frame('{"jsonrpc":"2.0","method":"initialized","params":{}}')
      .. frame('{"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}')
      .. frame('{"jsonrpc":"2.0","method":"exit","params":null}')
    local file = os.tmpname()
    local handle = io.open(file, 'w')
    handle:write(input)
    handle:close()
    local output = vim.fn.system(
      vim.fn.shellescape(NODE) .. ' ' .. vim.fn.shellescape(root .. '/bin/tdm-lsp.mjs') .. ' < ' .. vim.fn.shellescape(file)
    )
    os.remove(file)
    h.ok(not output:find('client/registerCapability', 1, true), 'registered a watcher the client cannot receive')
  end)
  h.it('ignores the client response to its own registration request', function()
    local function frame(body)
      return 'Content-Length: ' .. #body .. '\r\n\r\n' .. body
    end
    local input = frame('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"processId":null,"rootUri":null,"capabilities":{"workspace":{"didChangeWatchedFiles":{"dynamicRegistration":true}}}}}')
      .. frame('{"jsonrpc":"2.0","method":"initialized","params":{}}')
      .. frame('{"jsonrpc":"2.0","id":1,"result":null}')
      .. frame('{"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}')
      .. frame('{"jsonrpc":"2.0","method":"exit","params":null}')
    local file = os.tmpname()
    local handle = io.open(file, 'w')
    handle:write(input)
    handle:close()
    local output = vim.fn.system(
      vim.fn.shellescape(NODE) .. ' ' .. vim.fn.shellescape(root .. '/bin/tdm-lsp.mjs') .. ' < ' .. vim.fn.shellescape(file)
    )
    os.remove(file)
    local _, requests = output:gsub('"id":1', '')
    h.equal(requests, 2, 'the server answered the client response: ' .. output)
  end)
  h.it('refreshes every open document when a watched file changes', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = helpers.executable(
        dir .. '/fake-tandem',
        table.concat({
          '#!/bin/sh',
          'cmd="$1"',
          'file="$2"',
          'case "$cmd" in',
          '  check)',
          '    if grep -q BROKEN "$file"; then',
          '      printf "%s:1:1: Type error: broken\\n" "$file" >&2',
          '      exit 1',
          '    fi',
          '    exit 0',
          '    ;;',
          '  lint) exit 0 ;;',
          '  fmt) exit 0 ;;',
          'esac',
          'exit 0',
        }, '\n') .. '\n'
      )
      local first = helpers.write(dir .. '/one.tdm', { 'fn one(): void {}' })
      local second = helpers.write(dir .. '/two.tdm', { 'fn two(): void {}' })
      local buf1, client_id = start(dir, first)
      local buf2 = helpers.open(second)
      vim.lsp.buf_attach_client(buf2, client_id)
      h.equal(#vim.diagnostic.get(buf1), 0, 'expected no diagnostics before the change')
      h.equal(#vim.diagnostic.get(buf2), 0, 'expected no diagnostics before the change')
      helpers.write(dir .. '/one.tdm', { 'BROKEN' })
      helpers.write(dir .. '/two.tdm', { 'BROKEN' })
      vim.lsp.buf_notify(buf1, 'workspace/didChangeWatchedFiles', {
        changes = { { uri = vim.uri_from_bufnr(buf1), type = 2 } },
      })
      local arrived = helpers.wait_for(function()
        return #vim.diagnostic.get(buf1) > 0 and #vim.diagnostic.get(buf2) > 0
      end, TIMEOUT)
      h.ok(arrived, 'both open documents should refresh after a watched file change')
      stop(client_id)
    end)
  end)
  h.it('shows the member under a dot in hover', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'class Vec {',
        '  x: number;',
        '  add(o: Vec): Vec { return this; }',
        '}',
        'fn main(): void {',
        '  const v: Vec = new Vec();',
        '  println(v.add(v));',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/hover', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 6, character = 12 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'hover request failed: ' .. vim.inspect(response))
      local value = response.result and response.result.contents and response.result.contents.value or ''
      h.contains(value, 'add(o: Vec): Vec')
      stop(client_id)
    end)
  end)

  h.it('jumps to the member of a value type', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'class Vec {',
        '  x: number;',
        '  add(o: Vec): Vec { return this; }',
        '}',
        'fn main(): void {',
        '  const v: Vec = new Vec();',
        '  println(v.add(v));',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/definition', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 6, character = 12 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'definition request failed: ' .. vim.inspect(response))
      local location = response.result
      h.ok(location ~= nil, 'expected the member definition')
      h.equal(location.uri, vim.uri_from_bufnr(buf))
      h.equal(location.range.start.line, 2)
      stop(client_id)
    end)
  end)

  h.it('jumps to a member of a type in an imported file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export class Circle {',
        '  radius: number;',
        '  area(): number { return 0; }',
        '}',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Circle } from "./lib/geometry.tdm";',
        'fn main(): void {',
        '  const c: Circle = new Circle();',
        '  println(c.area());',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/definition', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 3, character = 12 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'definition request failed: ' .. vim.inspect(response))
      local location = response.result
      h.ok(location ~= nil, 'expected the member definition')
      h.equal(location.uri, vim.uri_from_fname(dir .. '/lib/geometry.tdm'))
      h.equal(location.range.start.line, 2)
      stop(client_id)
    end)
  end)

  h.it('returns nil for a member the type does not declare', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'class Vec {',
        '  x: number;',
        '}',
        'fn main(): void {',
        '  const v: Vec = new Vec();',
        '  println(v.missing);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/definition', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 5, character = 12 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'definition request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)
  h.it('names the source file for a member of an imported type in hover', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export class Circle {',
        '  radius: number;',
        '  area(): number { return 0; }',
        '}',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Circle } from "./lib/geometry.tdm";',
        'fn main(): void {',
        '  const c: Circle = new Circle();',
        '  println(c.area());',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/hover', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 3, character = 12 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'hover request failed: ' .. vim.inspect(response))
      local value = response.result and response.result.contents and response.result.contents.value or ''
      h.contains(value, 'area(): number')
      h.contains(value, './lib/geometry.tdm')
      stop(client_id)
    end)
  end)

  h.it('shows no member in hover when the receiver has no type', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void {',
        '  println(missing.thing);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/hover', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 1, character = 18 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'hover request failed: ' .. vim.inspect(response))
      h.equal(response.result, nil)
      stop(client_id)
    end)
  end)

local IMPORT_EXPORTS_LIB = {
  'export class Circle {',
  '  radius: number;',
  '  area(): number { return 0; }',
  '}',
  'export const PI: number = 3.14;',
  'export fn perimeter(r: number): number { return 0; }',
  'const hidden: number = 1;',
  'export type Radius = number;',
  'export enum Kind { A = 1, B }',
}

  h.it('completes the names an imported module exports', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', IMPORT_EXPORTS_LIB)
      local path = helpers.write(dir .. '/app.tdm', {
        'import { } from "./lib/geometry.tdm";',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 9 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      local labels = {}
      for _, item in ipairs(items) do
        table.insert(labels, item.label)
      end
      table.sort(labels)
      h.equal(table.concat(labels, ','), 'Circle,Kind,PI,Radius,perimeter')
      h.equal(completion_item(items, 'Circle').kind, 7)
      h.equal(completion_item(items, 'perimeter').kind, 3)
      h.equal(completion_item(items, 'PI').kind, 21)
      h.equal(completion_item(items, 'Kind').kind, 13)
      h.equal(completion_item(items, 'Radius').kind, 25)
      h.equal(completion_item(items, 'hidden'), nil)
      stop(client_id)
    end)
  end)

  h.it('filters the imported names by the typed prefix', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', IMPORT_EXPORTS_LIB)
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Ci } from "./lib/geometry.tdm";',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 11 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 1, 'expected only the matching export, got ' .. vim.inspect(items))
      h.equal(items[1].label, 'Circle')
      stop(client_id)
    end)
  end)

  h.it('completes the exports again after a comma inside the braces', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', IMPORT_EXPORTS_LIB)
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Circle, } from "./lib/geometry.tdm";',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 17 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 5, 'expected the five exports, got ' .. vim.inspect(items))
      h.equal(completion_item(items, 'Circle').kind, 7)
      stop(client_id)
    end)
  end)

  h.it('returns nothing for an import whose module cannot be found', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'import { } from "./lib/nope.tdm";',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 9 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      h.equal(#response.result.items, 0)
      stop(client_id)
    end)
  end)

  h.it('leaves completion after the braces to the normal list', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', IMPORT_EXPORTS_LIB)
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Circle } from "./lib/geometry.tdm";',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 44 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.ok(completion_item(items, 'abstract') ~= nil, 'expected the keyword list after the import: ' .. vim.inspect(items))
      stop(client_id)
    end)
  end)

  h.it('completes the exports of a module imported through a directory index', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/pkg/index.tdm', {
        'export fn helper(): void {}',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { } from "./lib/pkg";',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 9 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 1, 'expected the index export, got ' .. vim.inspect(items))
      h.equal(items[1].label, 'helper')
      h.equal(items[1].kind, 3)
      stop(client_id)
    end)
  end)

  h.it('advertises semanticTokensProvider with a legend', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', { 'fn main(): void {}' })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.semanticTokensProvider ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise semanticTokensProvider')
      local provider = client.server_capabilities.semanticTokensProvider
      h.equal(provider.full, true)
      h.equal(provider.legend.tokenTypes[6], 'function')
      h.equal(provider.legend.tokenTypes[8], 'parameter')
      h.equal(provider.legend.tokenModifiers[1], 'declaration')
      h.equal(provider.legend.tokenModifiers[2], 'readonly')
      stop(client_id)
    end)
  end)

  h.it('reports a function declaration and its call as function tokens', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number {',
        '  return a + b;',
        '}',
        'fn main(): void {',
        '  add(1, 2);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/semanticTokens/full', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'semanticTokens request failed: ' .. vim.inspect(response))
      local tokens = decode_semantic_tokens(response.result.data)
      local declaration = semantic_token(tokens, 0, 3)
      h.ok(declaration, 'expected the function declaration token: ' .. vim.inspect(tokens))
      h.equal(declaration.type, 'function')
      h.equal(declaration.length, 3)
      h.equal(declaration.modifiers, 1)
      local call = semantic_token(tokens, 4, 2)
      h.ok(call, 'expected the call token: ' .. vim.inspect(tokens))
      h.equal(call.type, 'function')
      h.equal(call.modifiers, 0)
      stop(client_id)
    end)
  end)

  h.it('reports a parameter declaration and its use as parameter tokens', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn add(a: number, b: number): number {',
        '  return a + b;',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/semanticTokens/full', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'semanticTokens request failed: ' .. vim.inspect(response))
      local tokens = decode_semantic_tokens(response.result.data)
      local declaration = semantic_token(tokens, 0, 7)
      h.ok(declaration, 'expected the parameter declaration token: ' .. vim.inspect(tokens))
      h.equal(declaration.type, 'parameter')
      h.equal(declaration.modifiers, 1)
      local use = semantic_token(tokens, 1, 9)
      h.ok(use, 'expected the parameter use token: ' .. vim.inspect(tokens))
      h.equal(use.type, 'parameter')
      h.equal(use.modifiers, 0)
      stop(client_id)
    end)
  end)

  h.it('reports a class, its type uses and a member after a dot', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'class Vec {',
        '  add(o: Vec): Vec { return this; }',
        '}',
        'const v: Vec = new Vec();',
        'println(v.add(v));',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/semanticTokens/full', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'semanticTokens request failed: ' .. vim.inspect(response))
      local tokens = decode_semantic_tokens(response.result.data)
      local declaration = semantic_token(tokens, 0, 6)
      h.ok(declaration, 'expected the class declaration token: ' .. vim.inspect(tokens))
      h.equal(declaration.type, 'class')
      h.equal(declaration.modifiers, 1)
      local annotation = semantic_token(tokens, 3, 9)
      h.ok(annotation, 'expected the type annotation token: ' .. vim.inspect(tokens))
      h.equal(annotation.type, 'class')
      h.equal(annotation.modifiers, 0)
      local constructed = semantic_token(tokens, 3, 19)
      h.ok(constructed, 'expected the constructed type token: ' .. vim.inspect(tokens))
      h.equal(constructed.type, 'class')
      local member = semantic_token(tokens, 4, 10)
      h.ok(member, 'expected the member token: ' .. vim.inspect(tokens))
      h.equal(member.type, 'property')
      stop(client_id)
    end)
  end)

  h.it('reports a const declaration as a readonly variable', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'const PI: number = 3.14;',
        'println(PI);',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/semanticTokens/full', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'semanticTokens request failed: ' .. vim.inspect(response))
      local tokens = decode_semantic_tokens(response.result.data)
      local declaration = semantic_token(tokens, 0, 6)
      h.ok(declaration, 'expected the const declaration token: ' .. vim.inspect(tokens))
      h.equal(declaration.type, 'variable')
      h.equal(declaration.modifiers, 3)
      local use = semantic_token(tokens, 1, 8)
      h.ok(use, 'expected the const use token: ' .. vim.inspect(tokens))
      h.equal(use.type, 'variable')
      h.equal(use.modifiers, 0)
      stop(client_id)
    end)
  end)

  h.it('reports a namespace import as a namespace token', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', {
        'export fn area(): number { return 0; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import * as geo from "./lib/geometry.tdm";',
        'fn main(): void {',
        '  geo.area();',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/semanticTokens/full', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'semanticTokens request failed: ' .. vim.inspect(response))
      local tokens = decode_semantic_tokens(response.result.data)
      local binding = semantic_token(tokens, 0, 12)
      h.ok(binding, 'expected the namespace binding token: ' .. vim.inspect(tokens))
      h.equal(binding.type, 'namespace')
      local use = semantic_token(tokens, 2, 2)
      h.ok(use, 'expected the namespace use token: ' .. vim.inspect(tokens))
      h.equal(use.type, 'namespace')
      stop(client_id)
    end)
  end)

  h.it('reports no token for a name it cannot resolve', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void {',
        '  println(missing);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/semanticTokens/full', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'semanticTokens request failed: ' .. vim.inspect(response))
      local tokens = decode_semantic_tokens(response.result.data)
      h.equal(semantic_token(tokens, 1, 10), nil, 'expected no token for missing: ' .. vim.inspect(tokens))
      stop(client_id)
    end)
  end)

  h.it('lists the folders an import source string can reach', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', { 'export class Circle {}' })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Circle } from "./',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 26 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 2, 'expected the folder and the current file, got ' .. vim.inspect(items))
      h.equal(items[1].label, './lib/')
      h.equal(items[1].kind, 19)
      h.equal(items[1].detail, 'folder')
      h.equal(items[1].textEdit.newText, './lib/')
      h.equal(items[1].textEdit.range.start.line, 0)
      h.equal(items[1].textEdit.range.start.character, 24)
      h.equal(items[1].textEdit.range['end'].character, 26)
      stop(client_id)
    end)
  end)

  h.it('lists the .tdm files in the directory an import names', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', { 'export class Circle {}' })
      helpers.write(dir .. '/lib/colors.tdm', { 'export const RED: number = 1;' })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Circle } from "./lib/',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 30 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 2, 'expected the two modules, got ' .. vim.inspect(items))
      h.equal(items[1].label, './lib/colors.tdm')
      h.equal(items[1].kind, 17)
      h.equal(items[1].detail, 'tandem module')
      h.equal(items[1].textEdit.newText, './lib/colors.tdm')
      h.equal(items[2].label, './lib/geometry.tdm')
      h.equal(items[2].textEdit.newText, './lib/geometry.tdm')
      stop(client_id)
    end)
  end)

  h.it('filters import paths by the typed prefix', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', { 'export class Circle {}' })
      helpers.write(dir .. '/lib/colors.tdm', { 'export const RED: number = 1;' })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Circle } from "./lib/ge',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 32 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 1, 'expected one matching module, got ' .. vim.inspect(items))
      h.equal(items[1].label, './lib/geometry.tdm')
      stop(client_id)
    end)
  end)

  h.it('lists the current directory for an empty import source', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', { 'export class Circle {}' })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Circle } from "',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 24 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      local items = response.result.items
      h.equal(#items, 2, 'expected the folder and the current file, got ' .. vim.inspect(items))
      h.equal(items[1].label, './lib/')
      h.equal(items[2].label, './app.tdm')
      stop(client_id)
    end)
  end)

  h.it('returns nothing for a directory the import names and does not have', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'import { Circle } from "./nope/',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 31 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      h.equal(#response.result.items, 0)
      stop(client_id)
    end)
  end)

  h.it('lists no import paths inside a string that is not an import source', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/geometry.tdm', { 'export class Circle {}' })
      local path = helpers.write(dir .. '/app.tdm', {
        'println("./lib/geometry.tdm");',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/completion', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 15 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'completion request failed: ' .. vim.inspect(response))
      for _, item in ipairs(response.result.items) do
        h.ok(item.kind ~= 17 and item.kind ~= 19, 'a path completion leaked outside an import: ' .. vim.inspect(item))
      end
      stop(client_id)
    end)
  end)
end)


h.describe('tdm-lsp call hierarchy', function()
  h.it('advertises callHierarchyProvider and prepares an item for a function', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn helper(x: number): number {',
        '  return x + 1;',
        '}',
        '',
        'const value = 1;',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('textDocument/prepareCallHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 4 },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'prepare failed: ' .. vim.inspect(response))
      local items = response.result
      h.ok(items ~= nil and #items == 1, 'expected one item, got ' .. vim.inspect(items))
      h.equal(items[1].name, 'helper')
      h.equal(items[1].kind, 12)
      h.equal(items[1].selectionRange.start.line, 0)
      h.equal(items[1].selectionRange.start.character, 3)
      h.equal(items[1].range['end'].line, 2)
      h.ok(
        client.server_capabilities.callHierarchyProvider == true,
        'expected callHierarchyProvider in the capabilities'
      )

      local named = client:request_sync('textDocument/prepareCallHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 4, character = 7 },
      }, TIMEOUT, buf)
      h.ok(named ~= nil and named.err == nil, 'prepare on a binding failed: ' .. vim.inspect(named))
      h.equal(named.result, nil, 'a binding is not a call hierarchy item')
      stop(client_id)
    end)
  end)

  h.it('lists the callers of a function with their call sites', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', {
        'fn helper(x: number): number {',
        '  return x + 1;',
        '}',
        '',
        'fn caller(): number {',
        '  const a = helper(1);',
        '  return helper(a);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local prepared = client:request_sync('textDocument/prepareCallHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 4 },
      }, TIMEOUT, buf)
      local items = prepared.result
      local incoming = client:request_sync('callHierarchy/incomingCalls', {
        item = items[1],
      }, TIMEOUT, buf)
      h.ok(incoming ~= nil and incoming.err == nil, 'incoming failed: ' .. vim.inspect(incoming))
      local calls = incoming.result
      h.ok(calls ~= nil and #calls == 1, 'expected one caller, got ' .. vim.inspect(calls))
      h.equal(calls[1].from.name, 'caller')
      h.equal(calls[1].from.selectionRange.start.line, 4)
      local rows = {}
      for _, range in ipairs(calls[1].fromRanges) do
        rows[#rows + 1] = range.start.line
      end
      h.equal(vim.inspect(rows), vim.inspect({ 5, 6 }))
      stop(client_id)
    end)
  end)

  h.it('lists the calls a function makes, imported ones included', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib.tdm', {
        'export fn twice(x: number): number {',
        '  return x * 2;',
        '}',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { twice } from "./lib.tdm";',
        '',
        'fn helper(x: number): number {',
        '  return x + 1;',
        '}',
        '',
        'fn main(): void {',
        '  const a = helper(1);',
        '  const b = twice(a);',
        '}',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local prepared = client:request_sync('textDocument/prepareCallHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 6, character = 4 },
      }, TIMEOUT, buf)
      local items = prepared.result
      h.ok(items ~= nil and #items == 1, 'expected the main item, got ' .. vim.inspect(items))
      local outgoing = client:request_sync('callHierarchy/outgoingCalls', {
        item = items[1],
      }, TIMEOUT, buf)
      h.ok(outgoing ~= nil and outgoing.err == nil, 'outgoing failed: ' .. vim.inspect(outgoing))
      local names = {}
      for _, call in ipairs(outgoing.result or {}) do
        names[#names + 1] = call.to.name
      end
      table.sort(names)
      h.equal(vim.inspect(names), vim.inspect({ 'helper', 'twice' }))
      stop(client_id)
    end)
  end)

  h.it('finds a caller in another file that imports the function', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local lib = helpers.write(dir .. '/lib.tdm', {
        'export fn twice(x: number): number {',
        '  return x * 2;',
        '}',
      })
      helpers.write(dir .. '/app.tdm', {
        'import { twice } from "./lib.tdm";',
        '',
        'fn caller(): number {',
        '  return twice(2);',
        '}',
      })
      local buf, client_id = start(dir, lib)
      local client = vim.lsp.get_client_by_id(client_id)
      local prepared = client:request_sync('textDocument/prepareCallHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 12 },
      }, TIMEOUT, buf)
      h.ok(prepared ~= nil and prepared.err == nil, 'prepare failed: ' .. vim.inspect(prepared))
      local items = prepared.result
      h.ok(items ~= nil and #items == 1, 'expected the library item, got ' .. vim.inspect(items))
      local calls = client:request_sync('callHierarchy/incomingCalls', { item = items[1] }, TIMEOUT, buf)
      h.ok(calls ~= nil and calls.err == nil, 'incoming failed: ' .. vim.inspect(calls))
      local found = calls.result or {}
      h.equal(#found, 1, 'expected one caller across files, got ' .. vim.inspect(found))
      h.equal(found[1].from.name, 'caller')
      stop(client_id)
    end)
  end)
end)

h.describe('tdm-lsp type hierarchy', function()
  local SAMPLE_TYPES = {
    'interface Shape {',
    '  area(): number;',
    '}',
    '',
    'class Base {',
    '}',
    '',
    'class Square extends Base implements Shape {',
    '  side: number;',
    '  area(): number { return 0; }',
    '}',
    '',
    'class Circle implements Shape {',
    '  radius: number;',
    '  area(): number { return 0; }',
    '}',
  }

  local function names(items)
    local out = {}
    for _, item in ipairs(items or {}) do
      out[#out + 1] = item.name
    end
    table.sort(out)
    return out
  end

  h.it('advertises typeHierarchyProvider and prepares a class and an interface', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE_TYPES)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local prepared = client:request_sync('textDocument/prepareTypeHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 7, character = 6 },
      }, TIMEOUT, buf)
      h.ok(prepared ~= nil and prepared.err == nil, 'prepare failed: ' .. vim.inspect(prepared))
      local items = prepared.result
      h.ok(items ~= nil and #items == 1, 'expected one item, got ' .. vim.inspect(items))
      h.equal(items[1].name, 'Square')
      h.equal(items[1].kind, 5)
      h.equal(items[1].selectionRange.start.line, 7)
      h.equal(items[1].range.start.line, 7)
      h.ok(
        client.server_capabilities.typeHierarchyProvider == true,
        'expected typeHierarchyProvider in the capabilities'
      )

      local shape = client:request_sync('textDocument/prepareTypeHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 10 },
      }, TIMEOUT, buf)
      h.ok(shape ~= nil and shape.err == nil, 'prepare on the interface failed')
      h.equal(shape.result[1].name, 'Shape')
      h.equal(shape.result[1].kind, 11)

      local binding = client:request_sync('textDocument/prepareTypeHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 8, character = 2 },
      }, TIMEOUT, buf)
      h.ok(binding ~= nil and binding.err == nil, 'prepare on a member failed')
      h.equal(binding.result, nil, 'a member is not a type hierarchy item')
      stop(client_id)
    end)
  end)

  h.it('lists both supertypes of a class that extends and implements', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE_TYPES)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local prepared = client:request_sync('textDocument/prepareTypeHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 7, character = 6 },
      }, TIMEOUT, buf)
      local supers = client:request_sync('typeHierarchy/supertypes', {
        item = prepared.result[1],
      }, TIMEOUT, buf)
      h.ok(supers ~= nil and supers.err == nil, 'supertypes failed: ' .. vim.inspect(supers))
      h.equal(vim.inspect(names(supers.result)), vim.inspect({ 'Base', 'Shape' }))
      local kinds = {}
      for _, item in ipairs(supers.result) do
        kinds[item.name] = item.kind
      end
      h.equal(kinds.Base, 5)
      h.equal(kinds.Shape, 11)
      stop(client_id)
    end)
  end)

  h.it('lists the classes that implement an interface', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE_TYPES)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local prepared = client:request_sync('textDocument/prepareTypeHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 0, character = 10 },
      }, TIMEOUT, buf)
      local subs = client:request_sync('typeHierarchy/subtypes', {
        item = prepared.result[1],
      }, TIMEOUT, buf)
      h.ok(subs ~= nil and subs.err == nil, 'subtypes failed: ' .. vim.inspect(subs))
      h.equal(vim.inspect(names(subs.result)), vim.inspect({ 'Circle', 'Square' }))
      local rows = {}
      for _, item in ipairs(subs.result) do
        rows[item.name] = item.selectionRange.start.line
      end
      h.equal(rows.Square, 7)
      h.equal(rows.Circle, 12)
      stop(client_id)
    end)
  end)

  h.it('lists the classes that extend a base class, and nothing below a leaf', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE_TYPES)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local base = client:request_sync('textDocument/prepareTypeHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 4, character = 6 },
      }, TIMEOUT, buf)
      h.ok(base ~= nil and base.err == nil, 'prepare on the base class failed')
      local below = client:request_sync('typeHierarchy/subtypes', {
        item = base.result[1],
      }, TIMEOUT, buf)
      h.ok(below ~= nil and below.err == nil, 'subtypes of the base failed: ' .. vim.inspect(below))
      h.equal(vim.inspect(names(below.result)), vim.inspect({ 'Square' }))

      local square = client:request_sync('textDocument/prepareTypeHierarchy', {
        textDocument = { uri = vim.uri_from_bufnr(buf) },
        position = { line = 7, character = 6 },
      }, TIMEOUT, buf)
      local leaf = client:request_sync('typeHierarchy/subtypes', {
        item = square.result[1],
      }, TIMEOUT, buf)
      h.ok(leaf ~= nil and leaf.err == nil, 'subtypes of a leaf failed: ' .. vim.inspect(leaf))
      h.equal(leaf.result, nil, 'a class nobody extends has no subtypes')
      stop(client_id)
    end)
  end)
end)

h.describe('tdm-lsp rename file operations', function()
  h.it('advertises the rename file operation', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      local path = helpers.write(dir .. '/app.tdm', SAMPLE)
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local advertised = helpers.wait_for(function()
        return client.server_capabilities.workspace ~= nil
          and client.server_capabilities.workspace.fileOperations ~= nil
          and client.server_capabilities.workspace.fileOperations.willRename ~= nil
      end, TIMEOUT)
      h.ok(advertised, 'tdm-lsp did not advertise workspace.fileOperations.willRename')
      local filters = client.server_capabilities.workspace.fileOperations.willRename.filters or {}
      local glob = filters[1] and filters[1].pattern and filters[1].pattern.glob
      h.equal(glob, '**/*.tdm')
      stop(client_id)
    end)
  end)

  h.it('rewrites an import when the imported file is renamed', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/units.tdm', {
        'export fn add(a: number, b: number): number { return a + b; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { add } from "./lib/units";',
        'fn main(): void { return; }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('workspace/willRenameFiles', {
        files = {
          {
            oldUri = vim.uri_from_fname(dir .. '/lib/units.tdm'),
            newUri = vim.uri_from_fname(dir .. '/lib/math.tdm'),
          },
        },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'willRenameFiles failed: ' .. vim.inspect(response))
      local edits = response.result and response.result.changes and response.result.changes[vim.uri_from_fname(path)]
      h.ok(edits ~= nil, 'expected an edit for the importing file, got ' .. vim.inspect(response.result))
      h.equal(#edits, 1)
      h.equal(edits[1].newText, './lib/math')
      h.equal(edits[1].range.start.line, 0)
      h.equal(edits[1].range.start.character, 21)
      h.equal(edits[1].range['end'].line, 0)
      h.equal(edits[1].range['end'].character, 32)
      stop(client_id)
    end)
  end)

  h.it('keeps the extension style of the import it rewrites', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/units.tdm', {
        'export fn add(a: number, b: number): number { return a + b; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { add } from "./lib/units.tdm";',
        'fn main(): void { return; }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('workspace/willRenameFiles', {
        files = {
          {
            oldUri = vim.uri_from_fname(dir .. '/lib/units.tdm'),
            newUri = vim.uri_from_fname(dir .. '/lib/math.tdm'),
          },
        },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'willRenameFiles failed: ' .. vim.inspect(response))
      local edits = response.result and response.result.changes and response.result.changes[vim.uri_from_fname(path)]
      h.ok(edits ~= nil, 'expected an edit for the importing file, got ' .. vim.inspect(response.result))
      h.equal(edits[1].newText, './lib/math.tdm')
      stop(client_id)
    end)
  end)

  h.it('points an index import at the renamed index file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/index.tdm', {
        'export fn add(a: number, b: number): number { return a + b; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'import { add } from "./lib";',
        'fn main(): void { return; }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('workspace/willRenameFiles', {
        files = {
          {
            oldUri = vim.uri_from_fname(dir .. '/lib/index.tdm'),
            newUri = vim.uri_from_fname(dir .. '/lib/units.tdm'),
          },
        },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'willRenameFiles failed: ' .. vim.inspect(response))
      local edits = response.result and response.result.changes and response.result.changes[vim.uri_from_fname(path)]
      h.ok(edits ~= nil, 'expected an edit for the importing file, got ' .. vim.inspect(response.result))
      h.equal(edits[1].newText, './lib/units')
      stop(client_id)
    end)
  end)

  h.it('rewrites the import relative to the importing file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/units.tdm', {
        'export fn add(a: number, b: number): number { return a + b; }',
      })
      local path = helpers.write(dir .. '/src/app.tdm', {
        'import { add } from "../lib/units";',
        'fn main(): void { return; }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('workspace/willRenameFiles', {
        files = {
          {
            oldUri = vim.uri_from_fname(dir .. '/lib/units.tdm'),
            newUri = vim.uri_from_fname(dir .. '/lib/math/units.tdm'),
          },
        },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'willRenameFiles failed: ' .. vim.inspect(response))
      local edits = response.result and response.result.changes and response.result.changes[vim.uri_from_fname(path)]
      h.ok(edits ~= nil, 'expected an edit for the importing file, got ' .. vim.inspect(response.result))
      h.equal(edits[1].newText, '../lib/math/units')
      stop(client_id)
    end)
  end)

  h.it('answers nothing when no file imports the renamed file', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/lib/units.tdm', {
        'export fn add(a: number, b: number): number { return a + b; }',
      })
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void { return; }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('workspace/willRenameFiles', {
        files = {
          {
            oldUri = vim.uri_from_fname(dir .. '/lib/units.tdm'),
            newUri = vim.uri_from_fname(dir .. '/lib/math.tdm'),
          },
        },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'willRenameFiles failed: ' .. vim.inspect(response))
      h.ok(response.result == nil or response.result == vim.NIL, 'expected no edits, got ' .. vim.inspect(response.result))
      stop(client_id)
    end)
  end)

  h.it('ignores a rename of a file that is not Tandem source', function()
    helpers.with_tempdir(function(dir)
      vim.env.TANDEM_BIN = fake_tandem(dir)
      helpers.write(dir .. '/notes.txt', { 'nothing' })
      local path = helpers.write(dir .. '/app.tdm', {
        'fn main(): void { return; }',
      })
      local buf, client_id = start(dir, path)
      local client = vim.lsp.get_client_by_id(client_id)
      local response = client:request_sync('workspace/willRenameFiles', {
        files = {
          {
            oldUri = vim.uri_from_fname(dir .. '/notes.txt'),
            newUri = vim.uri_from_fname(dir .. '/other.txt'),
          },
        },
      }, TIMEOUT, buf)
      h.ok(response ~= nil and response.err == nil, 'willRenameFiles failed: ' .. vim.inspect(response))
      h.ok(response.result == nil or response.result == vim.NIL, 'expected no edits, got ' .. vim.inspect(response.result))
      stop(client_id)
    end)
  end)

end)

h.run()
