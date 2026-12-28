local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root

h.describe('scripts/verify.fish', function()
  h.it('reports the filetype, parser, queries and buffer settings for a .tdm file', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/sample.tdm', {
        'fn main(): void {',
        '  return;',
        '}',
      })
      local result = vim.system({ 'fish', root .. '/scripts/verify.fish', path, '--clean' }, { text = true }):wait()
      h.equal(result.code, 0, 'verify.fish failed: ' .. tostring(result.stderr))
      h.contains(result.stdout, 'filetype:      tdm')
      h.contains(result.stdout, 'commentstring: // %s')
      h.contains(result.stdout, 'shiftwidth:    2')
      h.contains(result.stdout, "indentexpr:    v:lua.require'tandem.indent'.expr()")
      h.contains(result.stdout, 'parser:        active')
      h.contains(result.stdout, 'query highlights: loaded')
      h.contains(result.stdout, 'query folds:    loaded')
      h.contains(result.stdout, 'query injections: loaded')
      h.contains(result.stdout, 'query textobjects: loaded')
    end)
  end)

  h.it('prints usage and exits 2 without a file', function()
    local result = vim.system({ 'fish', root .. '/scripts/verify.fish' }, { text = true }):wait()
    h.equal(result.code, 2)
    h.contains(result.stderr, 'usage: scripts/verify.fish')
  end)

  h.it('resolves a relative file path from the caller directory', function()
    helpers.with_tempdir(function(dir)
      helpers.write(dir .. '/sample.tdm', {
        'fn main(): void {',
        '  return;',
        '}',
      })
      local result = vim
        .system({ 'fish', root .. '/scripts/verify.fish', 'sample.tdm', '--clean' }, { cwd = dir, text = true })
        :wait()
      h.equal(result.code, 0, 'verify.fish failed: ' .. tostring(result.stderr))
      h.contains(result.stdout, 'file:          ' .. dir .. '/sample.tdm')
      h.contains(result.stdout, 'filetype:      tdm')
    end)
  end)

  h.it('fails with a clear message when the file does not exist', function()
    helpers.with_tempdir(function(dir)
      local result = vim
        .system({ 'fish', root .. '/scripts/verify.fish', dir .. '/missing.tdm' }, { text = true })
        :wait()
      h.equal(result.code, 2)
      h.contains(result.stderr, 'no such file')
    end)
  end)

  h.it('accepts --clean before the file', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
      local result = vim.system({ 'fish', root .. '/scripts/verify.fish', '--clean', path }, { text = true }):wait()
      h.equal(result.code, 0, 'verify.fish failed: ' .. tostring(result.stderr))
      h.contains(result.stdout, 'filetype:      tdm')
    end)
  end)

  h.it('rejects an unknown option', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
      local result = vim
        .system({ 'fish', root .. '/scripts/verify.fish', path, '--bogus' }, { text = true })
        :wait()
      h.equal(result.code, 2)
      h.contains(result.stderr, 'unknown option: --bogus')
    end)
  end)

  h.it('prints usage for --help', function()
    local result = vim.system({ 'fish', root .. '/scripts/verify.fish', '--help' }, { text = true }):wait()
    h.equal(result.code, 0)
    h.contains(result.stdout, 'usage: scripts/verify.fish')
  end)

  h.it('handles a repository and file path with spaces', function()
    helpers.with_tempdir(function(dir)
      local parent = dir .. '/with space'
      vim.fn.mkdir(parent, 'p')
      local copy = parent .. '/tandem.nvim'
      local copied = vim.system({ 'cp', '-r', root, copy }, { text = true }):wait()
      h.equal(copied.code, 0, 'could not copy the repository: ' .. tostring(copied.stderr))
      local path = helpers.write(parent .. '/sample.tdm', { 'fn main(): void {}' })
      local result = vim.system({ 'fish', copy .. '/scripts/verify.fish', path, '--clean' }, { text = true }):wait()
      h.equal(result.code, 0, 'verify.fish failed: ' .. tostring(result.stderr))
      h.contains(result.stdout, 'filetype:      tdm')
      h.contains(result.stdout, 'parser:        active')
    end)
  end)

  h.it('exits with an error when the probe fails', function()
    helpers.with_tempdir(function(dir)
      local parent = dir .. '/broken'
      vim.fn.mkdir(parent, 'p')
      local copy = parent .. '/tandem.nvim'
      local copied = vim.system({ 'cp', '-r', root, copy }, { text = true }):wait()
      h.equal(copied.code, 0, 'could not copy the repository: ' .. tostring(copied.stderr))
      helpers.write(copy .. '/scripts/probe.lua', "error('probe exploded')\n")
      local path = helpers.write(parent .. '/sample.tdm', { 'fn main(): void {}' })
      local result = vim.system({ 'fish', copy .. '/scripts/verify.fish', path, '--clean' }, { text = true }):wait()
      h.equal(result.code, 1)
      h.contains(result.stderr, 'probe exploded')
    end)
  end)
end)

h.run()
