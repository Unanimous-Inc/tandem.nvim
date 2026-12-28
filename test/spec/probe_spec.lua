local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root

local function probe(path)
  return vim.system({ 'fish', root .. '/scripts/verify.fish', path, '--clean' }, { text = true }):wait()
end

h.describe('scripts/probe.lua', function()
  h.it('reports formatexpr and foldmethod', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
      local result = probe(path)
      h.equal(result.code, 0, 'verify.fish failed: ' .. tostring(result.stderr))
      h.contains(result.stdout, "formatexpr:    v:lua.require'tandem'.format_expr()")
      h.contains(result.stdout, 'foldmethod:    expr')
    end)
  end)

  h.it('reports the formatter and compiler', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
      local result = probe(path)
      h.equal(result.code, 0, 'verify.fish failed: ' .. tostring(result.stderr))
      h.contains(result.stdout, 'formatter:     ')
      h.contains(result.stdout, 'compiler:      ')
    end)
  end)

  h.it('reports the language server command', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
      local result = probe(path)
      h.equal(result.code, 0, 'verify.fish failed: ' .. tostring(result.stderr))
      h.contains(result.stdout, 'lsp command:   ')
    end)
  end)

  h.it('reports the language server capabilities', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
      local bin = dir .. '/bin'
      vim.fn.mkdir(bin, 'p')
      local linked = vim.system({ 'ln', '-sf', root .. '/bin/tdm-lsp.mjs', bin .. '/tdm-lsp' }, { text = true }):wait()
      h.equal(linked.code, 0, 'could not link tdm-lsp: ' .. tostring(linked.stderr))
      local output = vim.fn.system({
        'env',
        'PATH=' .. bin .. ':' .. vim.env.PATH,
        'fish',
        '--no-config',
        root .. '/scripts/verify.fish',
        path,
        '--clean',
      })
      h.equal(vim.v.shell_error, 0, 'verify.fish failed: ' .. tostring(output))
      h.contains(output, 'lsp caps:      ')
      h.contains(output, 'hoverProvider')
      h.contains(output, 'definitionProvider')
      h.contains(output, 'typeDefinitionProvider')
      h.contains(output, 'implementationProvider')
      h.contains(output, 'referencesProvider')
      h.contains(output, 'documentHighlightProvider')
      h.contains(output, 'completionProvider')
      h.contains(output, 'documentLinkProvider')
      h.contains(output, 'renameProvider')
      h.contains(output, 'documentSymbolProvider')
      h.contains(output, 'workspaceSymbolProvider')
      h.contains(output, 'signatureHelpProvider')
      h.contains(output, 'inlayHintProvider')
    end)
  end)
end)

h.run()
