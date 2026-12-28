local h = require('test.harness')
local helpers = require('test.helpers')

local function with_config(fn)
  local tandem = require('tandem')
  local saved = vim.deepcopy(tandem.config)
  local ok, err = xpcall(fn, debug.traceback)
  tandem.config = saved
  if not ok then
    error(err, 0)
  end
end

local function manifest(dir)
  return helpers.write(dir .. '/package.tdm', {
    '# a package with no dependencies',
    'name  = "units"',
    'entry = "main.tdm"',
    'deps  = []',
  })
end

local function source(dir)
  return helpers.write(dir .. '/main.tdm', { 'fn main(): void {}' })
end

h.describe('package.tdm filetype', function()
  h.it('gives package.tdm its own filetype', function()
    helpers.with_tempdir(function(dir)
      local path = manifest(dir)
      local buf = helpers.open(path)
      h.equal(vim.bo[buf].filetype, 'tandem-package')
    end)
  end)

  h.it('gives a nested package.tdm the same filetype', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/units/package.tdm', { 'name = "units"' })
      local buf = helpers.open(path)
      h.equal(vim.bo[buf].filetype, 'tandem-package')
    end)
  end)

  h.it('keeps a Tandem source file on the tdm filetype', function()
    helpers.with_tempdir(function(dir)
      local buf = helpers.open(source(dir))
      h.equal(vim.bo[buf].filetype, 'tdm')
    end)
  end)

  h.it('leaves a file named like the manifest on the tdm filetype', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/mypackage.tdm', { 'fn main(): void {}' })
      local buf = helpers.open(path)
      h.equal(vim.bo[buf].filetype, 'tdm')
    end)
  end)

  h.it('leaves the manifest buffer with no formatexpr', function()
    helpers.with_tempdir(function(dir)
      local buf = helpers.open(manifest(dir))
      h.equal(vim.bo[buf].formatexpr, '')
    end)
  end)

  h.it('sets the manifest commentstring to a hash comment', function()
    helpers.with_tempdir(function(dir)
      local buf = helpers.open(manifest(dir))
      h.equal(vim.bo[buf].commentstring, '# %s')
    end)
  end)

  h.it('does not attach the language server to a manifest', function()
    helpers.with_tempdir(function(dir)
      local tandem = require('tandem')
      local compat = require('tandem.compat')
      local buf = helpers.open(manifest(dir))
      h.equal(#compat.lsp_clients({ bufnr = buf, name = 'tdm-lsp' }), 0)
      h.equal(tandem.statusline(buf), '')
      h.ok(vim.wo.foldexpr ~= 'v:lua.vim.treesitter.foldexpr()', 'expected no tree-sitter folding')
    end)
  end)

  h.it('highlights the manifest through its syntax file', function()
    vim.cmd('syntax on')
    helpers.with_tempdir(function(dir)
      local buf = helpers.open(manifest(dir))
      h.equal(vim.b[buf].current_syntax, 'tandem-package')
      h.equal(vim.fn.hlexists('tandemPackageComment'), 1)
      h.equal(vim.fn.hlexists('tandemPackageKey'), 1)
    end)
  end)

  h.it('runs :TandemPkg from a manifest buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local log = dir .. '/args.log'
        local compiler = helpers.executable(
          dir .. '/tandem',
          '#!/bin/sh\nprintf "%s\\n" "$@" > "' .. log .. '"\nprintf "units\\t' .. dir .. '/main.tdm\\n"\nexit 0\n'
        )
        tandem.config.compiler = compiler
        local buf = helpers.open(manifest(dir))
        local out = tandem.pkg(buf)
        h.ok(type(out) == 'number', 'expected an output buffer, got ' .. vim.inspect(out))
        h.equal(vim.fn.readfile(log), { 'pkg', dir })
        pcall(vim.api.nvim_buf_delete, out, { force = true })
      end)
    end)
  end)

end)

h.run()
