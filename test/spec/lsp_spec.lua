local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root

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

local function start(dir, path)
  local buf = helpers.open(path)
  local client_id = vim.lsp.start({
    name = 'tdm-lsp',
    cmd = { 'node', root .. '/bin/tdm-lsp.mjs' },
    root_dir = dir,
  }, { bufnr = buf })
  h.ok(client_id ~= nil, 'vim.lsp.start returned nil')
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
      end, 5000)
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
      local first = client:request_sync('textDocument/formatting', params, 5000, buf)
      h.ok(first ~= nil and first.err == nil, 'formatting request failed: ' .. vim.inspect(first))
      h.ok(
        type(first.result) == 'table' and #first.result == 1,
        'expected one TextEdit, got ' .. vim.inspect(first.result)
      )
      h.equal(first.result[1].newText, 'fn main(): void {\n  return;\n}\n')
      helpers.set_lines(buf, { 'fn main(): void {', '  return;', '}', '' })
      local second = client:request_sync('textDocument/formatting', params, 5000, buf)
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
      end, 5000)
      h.ok(arrived, 'no diagnostics arrived')
      local client = vim.lsp.get_client_by_id(client_id)
      h.ok(client ~= nil, 'client disappeared')
      client:notify('textDocument/didClose', { textDocument = { uri = vim.uri_from_bufnr(buf) } })
      local cleared = helpers.wait_for(function()
        return #vim.diagnostic.get(buf) == 0
      end, 5000)
      h.ok(cleared, 'diagnostics were not cleared on close')
      stop(client_id)
    end)
  end)
end)

h.run()
