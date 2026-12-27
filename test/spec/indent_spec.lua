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

  h.it('computes the depth of a line from the lines above it', function()
    local indent = require('tandem.indent')
    local lines = {
      'fn f(): void {',
      '  if (true) {',
      '    return;',
      '  } else {',
      '    return;',
      '  }',
      '}',
    }
    h.equal(indent.compute(lines, 1, 2), 0)
    h.equal(indent.compute(lines, 2, 2), 2)
    h.equal(indent.compute(lines, 3, 2), 4)
    h.equal(indent.compute(lines, 4, 2), 2)
    h.equal(indent.compute(lines, 5, 2), 4)
    h.equal(indent.compute(lines, 6, 2), 2)
    h.equal(indent.compute(lines, 7, 2), 0)
  end)

  h.it('keeps a blank line at the depth of its block', function()
    local indent = require('tandem.indent')
    local lines = {
      'fn f(): void {',
      '  const x: number = 1;',
      '',
      '  return;',
      '}',
    }
    h.equal(indent.compute(lines, 3, 2), 2)
    h.equal(indent.compute(lines, 4, 2), 2)
  end)
end)

h.describe('indenting a Tandem buffer', function()
  h.it('indents the body after } else { and } else if (...) {', function()
    local result = reindent({
      'fn classify(n: number): string {',
      'if (n < 0) {',
      'return "neg";',
      '} else if (n == 0) {',
      'return "zero";',
      '} else {',
      'return "pos";',
      '}',
      '}',
    })
    h.equal(result, {
      'fn classify(n: number): string {',
      '  if (n < 0) {',
      '    return "neg";',
      '  } else if (n == 0) {',
      '    return "zero";',
      '  } else {',
      '    return "pos";',
      '  }',
      '}',
    })
  end)

  h.it('indents switch case bodies one level deeper than the label', function()
    local result = reindent({
      'fn pick(n: number): string {',
      'switch (n) {',
      'case 1:',
      'return "one";',
      'default:',
      'return "other";',
      '}',
      '}',
    })
    h.equal(result, {
      'fn pick(n: number): string {',
      '  switch (n) {',
      '    case 1:',
      '      return "one";',
      '    default:',
      '      return "other";',
      '  }',
      '}',
    })
  end)

  h.it('ignores brackets inside block comments', function()
    local result = reindent({
      'fn f(): void {',
      '/* { not a block',
      'still a comment } */',
      'const x: number = 1;',
      '/* { */ const y: number = 2;',
      '}',
    })
    h.equal(result, {
      'fn f(): void {',
      '  /* { not a block',
      '  still a comment } */',
      '  const x: number = 1;',
      '  /* { */ const y: number = 2;',
      '}',
    })
  end)

  h.it('ignores brackets inside multi-line template literals and keeps their text', function()
    local result = reindent({
      'fn f(): string {',
      'const s = `line {',
      'another } line`;',
      'return s;',
      '}',
    })
    h.equal(result, {
      'fn f(): string {',
      '  const s = `line {',
      'another } line`;',
      '  return s;',
      '}',
    })
  end)

  h.it('indents an arrow block one level from the line that opens it', function()
    local result = reindent({
      'fn test(): void {',
      'const timer = (async (): void => {',
      'return;',
      '})();',
      'const p = Promise.resolve("v").finally(() => {',
      'return 1;',
      '});',
      '}',
    })
    h.equal(result, {
      'fn test(): void {',
      '  const timer = (async (): void => {',
      '    return;',
      '  })();',
      '  const p = Promise.resolve("v").finally(() => {',
      '    return 1;',
      '  });',
      '}',
    })
  end)

  h.it('indents a multi-line call with an arrow argument', function()
    local result = reindent({
      'fn test(): void {',
      'foo(',
      '() => {',
      'return 1;',
      '}',
      ');',
      '}',
    })
    h.equal(result, {
      'fn test(): void {',
      '  foo(',
      '    () => {',
      '      return 1;',
      '    }',
      '  );',
      '}',
    })
  end)

  h.it('ignores brackets and // inside strings', function()
    local result = reindent({
      'fn f(): string {',
      'const s = "{ // }";',
      'return s;',
      '}',
    })
    h.equal(result, {
      'fn f(): string {',
      '  const s = "{ // }";',
      '  return s;',
      '}',
    })
  end)

  h.it('ignores brackets inside regular expression literals but not division', function()
    local result = reindent({
      'fn f(): void {',
      'const re = /[}]/;',
      'const x: number = 4 / 2;',
      'return;',
      '}',
    })
    h.equal(result, {
      'fn f(): void {',
      '  const re = /[}]/;',
      '  const x: number = 4 / 2;',
      '  return;',
      '}',
    })
  end)

  h.it('does not treat a destructuring brace as a block', function()
    local result = reindent({
      'fn f(): void {',
      'for (const { id, ok } of recs) {',
      'if (ok) ids += id;',
      '}',
      '}',
    })
    h.equal(result, {
      'fn f(): void {',
      '  for (const { id, ok } of recs) {',
      '    if (ok) ids += id;',
      '  }',
      '}',
    })
  end)

  h.it('indents a multi-line object literal by its brace', function()
    local result = reindent({
      'fn f(): void {',
      'const obj = {',
      'a: 1,',
      '};',
      '}',
    })
    h.equal(result, {
      'fn f(): void {',
      '  const obj = {',
      '    a: 1,',
      '  };',
      '}',
    })
  end)
end)

h.run()
