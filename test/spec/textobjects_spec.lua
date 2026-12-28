local h = require('test.harness')
local helpers = require('test.helpers')

local SOURCE = {
  '// A leading comment',
  '// and its second line',
  '',
  'fn add(a: f64, b: f64): f64 {',
  '  let s = a + b;',
  '  return s;',
  '}',
  '',
  'class Point {',
  '  x: f64 = 0.0;',
  '  len(): f64 {',
  '    return this.x;',
  '  }',
  '}',
  '',
  '/* a block comment */',
  '',
  'extern "libz.so.1" fn zlibVersion(): string;',
  '',
  'const double = (x: f64): f64 => x * 2;',
  '',
  'const apply = (x: f64): f64 => {',
  '  return x;',
  '};',
}

local function load(dir)
  local path = helpers.write(dir .. '/sample.tdm', SOURCE)
  helpers.open(path)
  return vim.api.nvim_get_current_buf()
end

local function range(capture, row, col)
  return require('tandem.textobjects').range(capture, { row, col })
end

h.describe('tandem.textobjects', function()
  h.it('loads the textobjects query', function()
    local textobjects = require('tandem.textobjects')
    h.ok(textobjects.query() ~= nil, 'expected queries/tandem/textobjects.scm to load')
  end)

  h.it('selects a function declaration around the cursor', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      local found = range('function.around', 4, 4)
      h.equal(vim.inspect(found), vim.inspect({ 3, 0, 6, 1 }))
    end)
  end)

  h.it('selects the inside of a function without its braces', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      local found = range('function.inside', 4, 4)
      h.equal(vim.inspect(found), vim.inspect({ 4, 2, 5, 11 }))
    end)
  end)

  h.it('selects a method through its definition', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      local found = range('function.around', 11, 4)
      h.equal(vim.inspect(found), vim.inspect({ 10, 2, 12, 3 }))
    end)
  end)

  h.it('selects a class around and inside', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      h.equal(vim.inspect(range('class.around', 9, 2)), vim.inspect({ 8, 0, 13, 1 }))
      h.equal(vim.inspect(range('class.inside', 9, 2)), vim.inspect({ 9, 2, 12, 3 }))
    end)
  end)

  h.it('reads adjacent line comments as one comment', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      local found = range('comment.around', 1, 4)
      h.equal(vim.inspect(found), vim.inspect({ 0, 0, 1, 22 }))
    end)
  end)

  h.it('selects a block comment and an extern declaration', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      h.equal(vim.inspect(range('comment.around', 15, 4)), vim.inspect({ 15, 0, 15, 21 }))
      h.equal(
        vim.inspect(range('function.around', 17, 12)),
        vim.inspect({ 17, 0, 17, #SOURCE[18] })
      )
    end)
  end)

  h.it('selects an arrow function body, expression and block', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      h.equal(vim.inspect(range('function.around', 19, 20)), vim.inspect({ 19, 15, 19, 37 }))
      h.equal(vim.inspect(range('function.inside', 22, 2)), vim.inspect({ 22, 2, 22, 11 }))
    end)
  end)

  h.it('returns nothing outside any node of the capture', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      h.equal(range('class.around', 4, 4), nil)
      h.equal(range('function.inside', 2, 0), nil)
    end)
  end)

  h.it('deletes the inside of a function with dif', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      vim.api.nvim_win_set_cursor(0, { 5, 4 })
      vim.api.nvim_feedkeys(vim.keycode('dif'), 'x', false)
      local lines = helpers.lines(vim.api.nvim_get_current_buf())
      h.equal(lines[4], 'fn add(a: f64, b: f64): f64 {')
      h.equal(lines[6], '}')
      h.ok(lines[5]:match('^%s*$') ~= nil, 'expected the body to be gone: ' .. tostring(lines[5]))
    end)
  end)

  h.it('deletes a whole function with daf', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      vim.api.nvim_win_set_cursor(0, { 5, 4 })
      vim.api.nvim_feedkeys(vim.keycode('daf'), 'x', false)
      local lines = helpers.lines(vim.api.nvim_get_current_buf())
      h.ok(not table.concat(lines, '\n'):find('fn add', 1, true), 'expected the function to be gone')
    end)
  end)

  h.it('selects a class in visual mode with vac', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      vim.api.nvim_win_set_cursor(0, { 10, 4 })
      vim.api.nvim_feedkeys(vim.keycode('vac'), 'x', false)
      h.equal(vim.fn.mode(), 'v', 'expected the mapping to select in visual mode')
      vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'x', false)
      local start_row = vim.fn.getpos("'<")[2]
      local end_row = vim.fn.getpos("'>")[2]
      h.equal(start_row, 9)
      h.equal(end_row, 14)
    end)
  end)

  h.it('leaves the cursor and the buffer alone when there is no text object', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      vim.api.nvim_win_set_cursor(0, { 3, 0 })
      local before = helpers.lines(vim.api.nvim_get_current_buf())
      vim.api.nvim_feedkeys(vim.keycode('daf'), 'x', false)
      h.equal(vim.inspect(helpers.lines(vim.api.nvim_get_current_buf())), vim.inspect(before))
      h.equal(vim.inspect(vim.api.nvim_win_get_cursor(0)), vim.inspect({ 3, 0 }))
    end)
  end)

  h.it('maps the text objects in Tandem buffers only', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/other.txt', { 'fn add(): void {}' })
      helpers.open(path)
      h.equal(vim.fn.maparg('af', 'o'), '')
      local tdm = helpers.write(dir .. '/sample.tdm', SOURCE)
      helpers.open(tdm)
      h.ok(vim.fn.maparg('af', 'o') ~= '', 'expected af to be mapped in a Tandem buffer')
    end)
  end)

  h.it('removes the mappings when setup turns text objects off', function()
    helpers.with_tempdir(function(dir)
      load(dir)
      h.ok(vim.fn.maparg('af', 'o') ~= '', 'expected af to be mapped first')
      require('tandem').setup({ textobjects = false })
      h.equal(vim.fn.maparg('af', 'o'), '')
      h.equal(vim.fn.maparg('a/', 'x'), '')
    end)
  end)
end)

h.run()
