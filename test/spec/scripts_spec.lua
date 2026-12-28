local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root

local function copy_repo(dir)
  local copy = dir .. '/tandem.nvim'
  local result = vim.system({ 'cp', '-r', root, copy }, { text = true }):wait()
  h.equal(result.code, 0, 'could not copy the repository: ' .. tostring(result.stderr))
  vim.fn.delete(copy .. '/.git', 'rf')
  vim.fn.delete(copy .. '/parser', 'rf')
  return copy
end

local function fake_tool_bin(dir, name, body)
  local bin = dir .. '/bin'
  vim.fn.mkdir(bin, 'p')
  for _, tool in ipairs({ 'find', 'sort', 'basename', 'dirname', 'realpath', 'mkdir' }) do
    local path = vim.fn.exepath(tool)
    if path ~= '' then
      vim.uv.fs_symlink(path, bin .. '/' .. tool)
    end
  end
  helpers.executable(bin .. '/' .. name, body)
  return bin
end

h.describe('scripts/test.fish', function()
  h.it('runs a spec by filter from another directory', function()
    helpers.with_tempdir(function(dir)
      local result = vim.system({ 'fish', root .. '/scripts/test.fish', 'filetype' }, { cwd = dir, text = true }):wait()
      h.equal(result.code, 0, 'test.fish failed: ' .. tostring(result.stderr))
      h.contains(result.stdout, 'filetype_spec.lua')
      h.contains(result.stdout, 'test: 1 spec files passed')
    end)
  end)

  h.it('fails when no spec matches the filter', function()
    helpers.with_tempdir(function(dir)
      local result = vim
        .system({ 'fish', root .. '/scripts/test.fish', 'no-such-spec' }, { cwd = dir, text = true })
        :wait()
      h.equal(result.code, 2)
      h.contains(result.stderr, "no spec matches 'no-such-spec'")
    end)
  end)

  h.it('builds the parser with gcc when cc is missing', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = dir .. '/grammar'
      vim.fn.mkdir(grammar .. '/src', 'p')
      helpers.write(grammar .. '/src/parser.c', 'int tandem_dummy(void) { return 0; }\n')
      local bin = fake_tool_bin(
        dir,
        'gcc',
        '#!/bin/sh\nout=\nwhile [ $# -gt 0 ]; do\n  if [ "$1" = "-o" ]; then out="$2"; shift 2; else shift; fi\ndone\n[ -n "$out" ] || exit 1\n: > "$out"\n'
      )
      local result = vim.system({ vim.fn.exepath('fish'), copy .. '/scripts/test.fish', 'no-such-spec' }, {
        env = { PATH = bin, TANDEM_TREESITTER = grammar },
        text = true,
      }):wait()
      h.equal(result.code, 2)
      h.contains(result.stdout, 'building parser/tandem.so')
      h.ok(vim.uv.fs_stat(copy .. '/parser/tandem.so') ~= nil, 'expected the parser file to be built')
      h.contains(result.stderr, "no spec matches 'no-such-spec'")
    end)
  end)

  h.it('builds the parser with the grammar external scanner', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = dir .. '/grammar'
      vim.fn.mkdir(grammar .. '/src', 'p')
      helpers.write(grammar .. '/src/parser.c', 'int tandem_dummy(void) { return 0; }\n')
      helpers.write(grammar .. '/src/scanner.c', 'int tandem_dummy_scanner(void) { return 0; }\n')
      local log = dir .. '/gcc-args'
      local bin = fake_tool_bin(
        dir,
        'gcc',
        '#!/bin/sh\nprintf \'%s\\n\' "$@" > ' .. log .. '\nout=\nwhile [ $# -gt 0 ]; do\n  if [ "$1" = "-o" ]; then out="$2"; shift 2; else shift; fi\ndone\n[ -n "$out" ] || exit 1\n: > "$out"\n'
      )
      local result = vim.system({ vim.fn.exepath('fish'), copy .. '/scripts/test.fish', 'no-such-spec' }, {
        env = { PATH = bin, TANDEM_TREESITTER = grammar },
        text = true,
      }):wait()
      h.equal(result.code, 2)
      h.contains(result.stdout, 'building parser/tandem.so')
      local args = helpers.read(log)
      h.contains(args, grammar .. '/src/parser.c')
      h.contains(args, grammar .. '/src/scanner.c')
    end)
  end)

  h.it('builds a grammar with no scanner without passing one', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = dir .. '/grammar'
      vim.fn.mkdir(grammar .. '/src', 'p')
      helpers.write(grammar .. '/src/parser.c', 'int tandem_dummy(void) { return 0; }\n')
      local log = dir .. '/gcc-args'
      local bin = fake_tool_bin(
        dir,
        'gcc',
        '#!/bin/sh\nprintf \'%s\\n\' "$@" > ' .. log .. '\nout=\nwhile [ $# -gt 0 ]; do\n  if [ "$1" = "-o" ]; then out="$2"; shift 2; else shift; fi\ndone\n[ -n "$out" ] || exit 1\n: > "$out"\n'
      )
      local result = vim.system({ vim.fn.exepath('fish'), copy .. '/scripts/test.fish', 'no-such-spec' }, {
        env = { PATH = bin, TANDEM_TREESITTER = grammar },
        text = true,
      }):wait()
      h.equal(result.code, 2)
      local args = helpers.read(log)
      h.contains(args, grammar .. '/src/parser.c')
      h.ok(not args:find('scanner.c', 1, true), 'a grammar with no scanner must not pass one to the compiler')
    end)
  end)

  h.it('fails the suite when the query copies drift from the grammar', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = dir .. '/grammar'
      for _, name in ipairs({ 'highlights', 'folds', 'injections' }) do
        helpers.write(grammar .. '/queries/' .. name .. '.scm', '; a query the plugin does not carry\n')
      end
      local result = vim.system({ vim.fn.exepath('fish'), copy .. '/scripts/test.fish', 'filetype' }, {
        env = { TANDEM_TREESITTER = grammar },
        text = true,
      }):wait()
      h.equal(result.code, 1)
      h.contains(result.stderr, 'query copies differ')
      h.contains(result.stderr, 'scripts/sync-queries.fish')
      h.ok(not result.stdout:find('filetype_spec.lua', 1, true), 'no spec should run while the copies are out of date')
    end)
  end)

  h.it('runs the suite when the query copies match the grammar', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = dir .. '/grammar'
      helpers.write(copy .. '/parser/tandem.so', 'dummy parser')
      for _, name in ipairs({ 'highlights', 'folds', 'injections' }) do
        local source = helpers.read(copy .. '/queries/tandem/' .. name .. '.scm')
        helpers.write(grammar .. '/queries/' .. name .. '.scm', source)
      end
      local result = vim.system({ vim.fn.exepath('fish'), copy .. '/scripts/test.fish', 'filetype' }, {
        env = { TANDEM_TREESITTER = grammar },
        text = true,
      }):wait()
      h.ok(
        not result.stderr:find('query copies differ', 1, true),
        'the drift guard refused a copy that matches the grammar: ' .. tostring(result.stderr)
      )
      h.contains(result.stdout, '== ')
    end)
  end)

  h.it('reports a parser build failure', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = dir .. '/grammar'
      vim.fn.mkdir(grammar .. '/src', 'p')
      helpers.write(grammar .. '/src/parser.c', 'int tandem_dummy(void) { return 0; }\n')
      local bin = fake_tool_bin(dir, 'gcc', '#!/bin/sh\nexit 1\n')
      local result = vim.system({ vim.fn.exepath('fish'), copy .. '/scripts/test.fish', 'no-such-spec' }, {
        env = { PATH = bin, TANDEM_TREESITTER = grammar },
        text = true,
      }):wait()
      h.equal(result.code, 2)
      h.contains(result.stderr, 'parser build failed')
    end)
  end)

  h.it('matches the filter literally', function()
    helpers.with_tempdir(function(dir)
      local result = vim
        .system({ vim.fn.exepath('fish'), root .. '/scripts/test.fish', '[' }, { cwd = dir, text = true })
        :wait()
      h.equal(result.code, 2)
      h.contains(result.stderr, "no spec matches '['")
      h.ok(
        not result.stderr:find('Regular expression compile error', 1, true),
        'filter was treated as a regex: ' .. tostring(result.stderr)
      )
    end)
  end)

  h.it('prints usage for --help', function()
    local result = vim.system({ vim.fn.exepath('fish'), root .. '/scripts/test.fish', '--help' }, { text = true }):wait()
    h.equal(result.code, 0)
    h.contains(result.stdout, 'usage: scripts/test.fish')
  end)

  h.it('rejects an unknown option', function()
    local result = vim.system({ vim.fn.exepath('fish'), root .. '/scripts/test.fish', '--bogus' }, { text = true }):wait()
    h.equal(result.code, 2)
    h.contains(result.stderr, 'unknown option: --bogus')
  end)

  h.it('rejects an extra argument', function()
    local result = vim
      .system({ vim.fn.exepath('fish'), root .. '/scripts/test.fish', 'format', 'lsp' }, { text = true })
      :wait()
    h.equal(result.code, 2)
    h.contains(result.stderr, 'unexpected argument: lsp')
  end)
end)

h.run()
