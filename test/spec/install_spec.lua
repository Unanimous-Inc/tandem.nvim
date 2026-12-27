local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root

local function copy_repo(dir)
  local copy = dir .. '/tandem.nvim'
  local result = vim.system({ 'cp', '-r', root, copy }, { text = true }):wait()
  h.equal(result.code, 0, 'could not copy the repository: ' .. tostring(result.stderr))
  vim.fn.delete(copy .. '/.git', 'rf')
  vim.fn.delete(copy .. '/parser', 'rf')
  vim.fn.mkdir(copy .. '/parser', 'p')
  helpers.write(copy .. '/parser/tandem.so', 'dummy parser')
  return copy
end

local function install(copy, data, extra)
  local args = { 'fish', copy .. '/scripts/install.fish', '--data-dir', data, '--skip-parser', '--no-lsp-links' }
  for _, arg in ipairs(extra or {}) do
    args[#args + 1] = arg
  end
  return vim.system(args, { text = true }):wait()
end

local function is_link(path)
  local stat = vim.uv.fs_lstat(path)
  return stat ~= nil and stat.type == 'link'
end

h.describe('scripts/install.fish', function()
  h.it('links the plugin into the site tree and copies the parser', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local data = dir .. '/data'
      local result = install(copy, data)
      h.equal(result.code, 0, 'install.fish failed: ' .. tostring(result.stderr))
      h.contains(result.stdout, 'linked the plugin')
      h.contains(result.stdout, 'parser at ' .. data .. '/site/parser/tandem.so')
      for _, path in ipairs({
        'ftdetect/tdm.lua',
        'ftplugin/tdm.lua',
        'indent/tdm.lua',
        'plugin/tandem.lua',
        'lua/tandem',
        'queries/tandem',
      }) do
        local installed = data .. '/site/' .. path
        h.ok(is_link(installed), installed .. ' should be a symlink')
        h.equal(vim.fn.resolve(installed), copy .. '/' .. path)
      end
      local parser = data .. '/site/parser/tandem.so'
      h.ok(not is_link(parser), 'the parser should be copied, not linked')
      h.equal(helpers.read(parser), 'dummy parser')
    end)
  end)

  h.it('copies the files instead of linking them with --copy', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local data = dir .. '/data'
      local result = install(copy, data, { '--copy' })
      h.equal(result.code, 0, 'install.fish --copy failed: ' .. tostring(result.stderr))
      h.contains(result.stdout, 'copied the plugin')
      for _, path in ipairs({
        'ftdetect/tdm.lua',
        'ftplugin/tdm.lua',
        'indent/tdm.lua',
        'plugin/tandem.lua',
        'lua/tandem/init.lua',
        'queries/tandem/highlights.scm',
      }) do
        local installed = data .. '/site/' .. path
        h.ok(not is_link(installed), installed .. ' should be a regular file')
        h.equal(helpers.read(installed), helpers.read(copy .. '/' .. path))
      end
    end)
  end)

  h.it('refuses to report success without a parser', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      vim.fn.delete(copy .. '/parser/tandem.so')
      local result = install(copy, dir .. '/data')
      h.equal(result.code, 1)
      h.contains(result.stderr, 'NO PARSER')
    end)
  end)

  h.it('fails with a clear message when the grammar has no parser.c', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = dir .. '/empty-treesitter'
      vim.fn.mkdir(grammar, 'p')
      local result = vim
        .system({
          'fish',
          copy .. '/scripts/install.fish',
          '--treesitter',
          grammar,
          '--data-dir',
          dir .. '/data',
          '--no-lsp-links',
        }, { text = true })
        :wait()
      h.equal(result.code, 1)
      h.contains(result.stderr, 'no ' .. grammar .. '/src/parser.c')
    end)
  end)

  local function fake_cc(dir, log)
    local bin = dir .. '/bin'
    vim.fn.mkdir(bin, 'p')
    helpers.executable(
      bin .. '/cc',
      '#!/bin/sh\nprintf \'%s\\n\' "$@" > ' .. log .. '\nout=\nwhile [ $# -gt 0 ]; do\n  if [ "$1" = "-o" ]; then out="$2"; shift 2; else shift; fi\ndone\n[ -n "$out" ] || exit 1\n: > "$out"\n'
    )
    return bin
  end

  h.it('compiles the grammar external scanner beside the parser', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = dir .. '/grammar'
      helpers.write(grammar .. '/src/parser.c', 'int tree_sitter_tandem(void) { return 0; }\n')
      helpers.write(grammar .. '/src/scanner.c', 'int tree_sitter_tandem_external_scanner_create(void) { return 0; }\n')
      local log = dir .. '/cc-args'
      local bin = fake_cc(dir, log)
      local result = vim
        .system({
          'fish',
          copy .. '/scripts/install.fish',
          '--treesitter',
          grammar,
          '--data-dir',
          dir .. '/data',
          '--no-lsp-links',
        }, { env = { PATH = bin .. ':' .. vim.env.PATH }, text = true })
        :wait()
      h.equal(result.code, 0, 'install.fish failed: ' .. tostring(result.stderr))
      local args = helpers.read(log)
      h.contains(args, grammar .. '/src/parser.c')
      h.contains(args, grammar .. '/src/scanner.c')
    end)
  end)

  h.it('builds a grammar without a scanner the way it always did', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = dir .. '/grammar'
      helpers.write(grammar .. '/src/parser.c', 'int tree_sitter_tandem(void) { return 0; }\n')
      local log = dir .. '/cc-args'
      local bin = fake_cc(dir, log)
      local result = vim
        .system({
          'fish',
          copy .. '/scripts/install.fish',
          '--treesitter',
          grammar,
          '--data-dir',
          dir .. '/data',
          '--no-lsp-links',
        }, { env = { PATH = bin .. ':' .. vim.env.PATH }, text = true })
        :wait()
      h.equal(result.code, 0, 'install.fish failed: ' .. tostring(result.stderr))
      local args = helpers.read(log)
      h.contains(args, grammar .. '/src/parser.c')
      h.ok(not args:find('scanner.c', 1, true), 'a grammar with no scanner must not pass one to the compiler')
    end)
  end)

  h.it('prints usage with --help', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = vim.system({ 'fish', copy .. '/scripts/install.fish', '--help' }, { text = true }):wait()
      h.equal(result.code, 0)
      h.contains(result.stdout, 'Usage: scripts/install.fish')
    end)
  end)

  h.it('resolves a relative --data-dir from the caller directory', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = vim.system({
        'fish',
        copy .. '/scripts/install.fish',
        '--data-dir',
        'data',
        '--skip-parser',
        '--no-lsp-links',
      }, { cwd = dir, text = true }):wait()
      h.equal(result.code, 0, 'install.fish failed: ' .. tostring(result.stderr))
      h.ok(is_link(dir .. '/data/site/ftdetect/tdm.lua'), 'expected the link under the caller-relative data dir')
      h.ok(vim.uv.fs_stat(copy .. '/scripts/data') == nil, 'the script must not create data under scripts/')
    end)
  end)

  h.it('resolves a relative --treesitter path from the caller directory', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      vim.fn.delete(copy .. '/parser', 'rf')
      local grammar = dir .. '/grammar'
      vim.fn.mkdir(grammar .. '/src', 'p')
      helpers.write(grammar .. '/src/parser.c', 'int tandem_dummy(void) { return 0; }\n')
      local result = vim.system({
        'fish',
        copy .. '/scripts/install.fish',
        '--treesitter',
        'grammar',
        '--data-dir',
        'data',
        '--no-lsp-links',
      }, { cwd = dir, text = true }):wait()
      h.equal(result.code, 0, 'install.fish failed: ' .. tostring(result.stderr))
      h.ok(vim.uv.fs_stat(dir .. '/data/site/parser/tandem.so') ~= nil, 'expected the built parser in the site tree')
    end)
  end)

  h.it('lets --treesitter win over TANDEM_TREESITTER', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      vim.fn.delete(copy .. '/parser', 'rf')
      local grammar = dir .. '/grammar'
      vim.fn.mkdir(grammar .. '/src', 'p')
      helpers.write(grammar .. '/src/parser.c', 'int tandem_dummy(void) { return 0; }\n')
      local result = vim.system({
        'fish',
        copy .. '/scripts/install.fish',
        '--treesitter',
        grammar,
        '--data-dir',
        dir .. '/data',
        '--no-lsp-links',
      }, { cwd = dir, env = { TANDEM_TREESITTER = dir .. '/nonexistent' }, text = true }):wait()
      h.equal(result.code, 0, 'flag did not win: ' .. tostring(result.stderr))
    end)
  end)

  h.it('fails when --treesitter has no value', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = vim.system({ 'fish', copy .. '/scripts/install.fish', '--treesitter' }, { text = true }):wait()
      h.equal(result.code, 2)
      h.contains(result.stderr, 'needs a path')
    end)
  end)

  h.it('fails when --data-dir has no value', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = vim.system({ 'fish', copy .. '/scripts/install.fish', '--data-dir' }, { text = true }):wait()
      h.equal(result.code, 2)
      h.contains(result.stderr, 'needs a directory')
    end)
  end)

  h.it('fails clearly when there is no grammar checkout to build from', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      vim.fn.delete(copy .. '/parser', 'rf')
      local result = vim.system({
        'fish',
        copy .. '/scripts/install.fish',
        '--data-dir',
        dir .. '/data',
        '--no-lsp-links',
      }, { cwd = dir, text = true }):wait()
      h.equal(result.code, 1)
      h.contains(result.stderr, 'no tandem-treesitter checkout')
    end)
  end)

  h.it('installs the text without a grammar checkout when --skip-parser is given', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = vim.system({
        'fish',
        copy .. '/scripts/install.fish',
        '--data-dir',
        dir .. '/data',
        '--skip-parser',
        '--no-lsp-links',
      }, { cwd = dir, text = true }):wait()
      h.equal(result.code, 0, 'install.fish failed: ' .. tostring(result.stderr))
      h.ok(is_link(dir .. '/data/site/ftdetect/tdm.lua'), 'expected the plugin to be linked')
    end)
  end)

  h.it('rejects an unknown option', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = vim.system({ 'fish', copy .. '/scripts/install.fish', '--bogus' }, { text = true }):wait()
      h.equal(result.code, 2)
      h.contains(result.stderr, 'unknown option: --bogus')
    end)
  end)

  h.it('rejects a flag as the --treesitter value', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = vim
        .system({ 'fish', copy .. '/scripts/install.fish', '--treesitter', '--copy' }, { text = true })
        :wait()
      h.equal(result.code, 2)
      h.contains(result.stderr, '--treesitter needs a path')
    end)
  end)

  h.it('rejects a flag as the --data-dir value', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = vim
        .system({ 'fish', copy .. '/scripts/install.fish', '--data-dir', '--copy' }, { text = true })
        :wait()
      h.equal(result.code, 2)
      h.contains(result.stderr, '--data-dir needs a directory')
    end)
  end)

  h.it('fails when --treesitter names a missing directory', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local missing = dir .. '/missing-grammar'
      local result = vim.system({
        'fish',
        copy .. '/scripts/install.fish',
        '--treesitter',
        missing,
        '--data-dir',
        dir .. '/data',
        '--skip-parser',
        '--no-lsp-links',
      }, { text = true }):wait()
      h.equal(result.code, 2)
      h.contains(result.stderr, 'no such treesitter directory: ' .. missing)
      h.ok(vim.uv.fs_stat(dir .. '/data') == nil, 'expected no install to happen')
    end)
  end)

  h.it('replaces a previous link install when --copy is given', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local data = dir .. '/data'
      local linked = install(copy, data)
      h.equal(linked.code, 0, 'link install failed: ' .. tostring(linked.stderr))
      local copied = install(copy, data, { '--copy' })
      h.equal(copied.code, 0, 'copy install failed: ' .. tostring(copied.stderr))
      h.equal(copied.stderr, '')
      for _, path in ipairs({
        'ftdetect/tdm.lua',
        'ftplugin/tdm.lua',
        'indent/tdm.lua',
        'plugin/tandem.lua',
        'lua/tandem/init.lua',
        'queries/tandem/highlights.scm',
      }) do
        local installed = data .. '/site/' .. path
        h.ok(not is_link(installed), installed .. ' should be a regular file')
        h.equal(helpers.read(installed), helpers.read(copy .. '/' .. path))
      end
    end)
  end)

  h.it('fails when --copy cannot place a file', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local data = dir .. '/data'
      helpers.write(data .. '/site/ftdetect', 'not a directory')
      local result = install(copy, data, { '--copy' })
      h.equal(result.code, 1)
      h.contains(result.stderr, 'FAILED to copy')
    end)
  end)

  h.it('replaces a previous copy install when linking', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local data = dir .. '/data'
      local copied = install(copy, data, { '--copy' })
      h.equal(copied.code, 0, 'copy install failed: ' .. tostring(copied.stderr))
      local linked = install(copy, data)
      h.equal(linked.code, 0, 'link install failed: ' .. tostring(linked.stderr))
      h.equal(linked.stderr, '')
      for _, path in ipairs({
        'ftdetect/tdm.lua',
        'ftplugin/tdm.lua',
        'indent/tdm.lua',
        'plugin/tandem.lua',
        'lua/tandem',
        'queries/tandem',
      }) do
        local installed = data .. '/site/' .. path
        h.ok(is_link(installed), installed .. ' should be a symlink')
        h.equal(vim.fn.resolve(installed), copy .. '/' .. path)
      end
      h.ok(vim.uv.fs_stat(data .. '/site/lua/tandem/tandem') == nil, 'expected no nested symlink')
    end)
  end)

  h.it('fails when linking cannot place a link', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local data = dir .. '/data'
      helpers.write(data .. '/site/ftdetect', 'not a directory')
      local result = install(copy, data)
      h.equal(result.code, 1)
      h.contains(result.stderr, 'FAILED to link')
    end)
  end)
end)

h.run()
