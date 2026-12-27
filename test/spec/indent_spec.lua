local h = require('test.harness')
local helpers = require('test.helpers')

local function reindent(lines)
  return helpers.with_tempdir(function(dir)
    local path = helpers.write(dir .. '/sample.tdm', lines)
    helpers.open(path)
    vim.cmd('normal! gg=G')
    return helpers.lines(vim.api.nvim_get_current_buf())
  end)
end

h.describe('indent module', function()
  h.it('loads as tandem.indent and points indentexpr at it', function()
    local indent = require('tandem.indent')
    h.equal(type(indent.compute), 'function')
    h.equal(type(indent.expr), 'function')
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
      local buf = helpers.open(path)
      h.equal(vim.bo[buf].indentexpr, indent.expr_string)
      h.equal(vim.bo[buf].indentexpr, "v:lua.require'tandem.indent'.expr()")
    end)
  end)
end)

h.describe('indenting a Tandem buffer', function()
  h.it('indents a block body and its closing brace', function()
    local result = reindent({
      'fn f(): void {',
      'return;',
      '}',
    })
    h.equal(result, {
      'fn f(): void {',
      '  return;',
      '}',
    })
  end)
end)

h.run()
