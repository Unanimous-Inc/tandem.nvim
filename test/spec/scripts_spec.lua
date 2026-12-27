local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root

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
end)

h.run()
