local h = require('test.harness')
local helpers = require('test.helpers')

local SAMPLE = {
  '// a comment',
  '/* a block comment */',
  'const answer: number = 42;',
  'fn greet(name: string): string {',
  '  if (name == "world") {',
  '    return "hello, " + name;',
  '  }',
  '  return name;',
  '}',
  'class Greeter {',
  '  prefix: string = "hi";',
  '  greet(name: string): string { return this.prefix + name; }',
  '}',
}

local function captures(lines, query_name)
  local found = {}
  helpers.with_tempdir(function(dir)
    local path = helpers.write(dir .. '/sample.tdm', lines)
    local buf = helpers.open(path)
    local parser = vim.treesitter.get_parser(buf, 'tandem')
    local root = parser:parse()[1]:root()
    h.ok(not root:has_error(), 'sample should parse without errors')
    local query = assert(vim.treesitter.query.get('tandem', query_name))
    for id, node in query:iter_captures(root, buf, 0, -1) do
      local name = query.captures[id]
      local text = vim.treesitter.get_node_text(node, buf)
      found[name] = found[name] or {}
      table.insert(found[name], text)
    end
  end)
  return found
end

local function has(list, value)
  for _, item in ipairs(list or {}) do
    if item == value then
      return true
    end
  end
  return false
end

h.describe('tree-sitter parser and queries', function()
  h.it('loads the tandem parser', function()
    local ok, err = pcall(vim.treesitter.language.add, 'tandem')
    h.ok(ok, 'parser did not load: ' .. tostring(err))
  end)

  for _, name in ipairs({ 'highlights', 'folds', 'injections' }) do
    h.it('loads the ' .. name .. ' query', function()
      local query, err = vim.treesitter.query.get('tandem', name)
      h.ok(query ~= nil, name .. ' query missing: ' .. tostring(err))
    end)
  end

  h.it('highlights keywords, types, strings, numbers and comments', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/sample.tdm', SAMPLE)
      local buf = helpers.open(path)
      local parser = vim.treesitter.get_parser(buf, 'tandem')
      local root = parser:parse()[1]:root()
      h.ok(not root:has_error(), 'the sample should parse without errors')
      local query = assert(vim.treesitter.query.get('tandem', 'highlights'))
      local seen = {}
      for id, _ in query:iter_captures(root, buf, 0, -1) do
        seen[query.captures[id]] = true
      end
      for _, capture in ipairs({ 'keyword', 'type', 'string', 'number', 'comment', 'function' }) do
        h.ok(
          seen[capture],
          'expected a @' .. capture .. ' capture; saw ' .. vim.inspect(vim.tbl_keys(seen))
        )
      end
    end)
  end)

  h.it('folds blocks and literals', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/sample.tdm', SAMPLE)
      local buf = helpers.open(path)
      local parser = vim.treesitter.get_parser(buf, 'tandem')
      local root = parser:parse()[1]:root()
      local query = assert(vim.treesitter.query.get('tandem', 'folds'))
      local folds = 0
      for _ in query:iter_matches(root, buf, 0, -1) do
        folds = folds + 1
      end
      h.ok(folds >= 2, 'expected at least two fold regions, got ' .. folds)
    end)
  end)

  h.it('ships an injections query with no injections', function()
    local query = assert(vim.treesitter.query.get('tandem', 'injections'))
    h.equal(#query.captures, 0)
  end)

  h.it('folds object and array patterns', function()
    local folds = captures({
      'fn dist({ x, y }: Point): f64 {',
      '  return x + y;',
      '}',
      'fn sumFirstAndThird([a, , c]: f64[]): f64 {',
      '  return a + c;',
      '}',
    }, 'folds').fold
    h.ok(has(folds, '{ x, y }'), 'expected the object pattern to fold')
    h.ok(has(folds, '[a, , c]'), 'expected the array pattern to fold')
  end)

  h.it('folds interface and extern parameter lists', function()
    local folds = captures({
      'interface I {',
      '  f(x: f64): void;',
      '}',
      'extern "m" fn cos(y: f64): f64;',
    }, 'folds').fold
    h.ok(has(folds, '(x: f64)'), 'expected the interface parameter list to fold')
    h.ok(has(folds, '(y: f64)'), 'expected the extern parameter list to fold')
  end)

  h.it('highlights the kind and is operators', function()
    local operators = captures({
      'const a = kind value;',
      'const b = value is Box;',
    }, 'highlights')['keyword.operator']
    h.ok(has(operators, 'kind'), 'expected kind to be a keyword operator')
    h.ok(has(operators, 'is'), 'expected is to be a keyword operator')
  end)

  h.it('highlights qualified types and get/set accessors', function()
    local found = captures({
      'fn rect(node: flex.LayoutNode): ui.TextRenderable {',
      '  return node;',
      '}',
      'class Half {',
      '  get value(self: Half): f64 { return self.private; }',
      '  set value(self: Half, v: f64) { self.private = v; }',
      '}',
    }, 'highlights')
    for _, name in ipairs({ 'flex', 'LayoutNode', 'ui', 'TextRenderable' }) do
      h.ok(has(found.type, name), 'expected ' .. name .. ' to be highlighted as a type')
    end
    h.ok(has(found.keyword, 'get'), 'expected get to be a keyword')
    h.ok(has(found.keyword, 'set'), 'expected set to be a keyword')
  end)

  h.it('highlights shorthand pattern bindings as variables', function()
    local variables = captures({
      'fn dist({ x, y }: Point): f64 {',
      '  return x + y;',
      '}',
    }, 'highlights').variable
    h.ok(has(variables, 'x'), 'expected x to be highlighted as a variable')
    h.ok(has(variables, 'y'), 'expected y to be highlighted as a variable')
  end)

  h.it('highlights extern declarations and unsafe blocks', function()
    local found = captures({
      'extern "m" fn cos(x: f64): f64;',
      'extern load "libz.so.1" fn zlibVersion(): cstring;',
      'unsafe {',
      '  let x = 1;',
      '}',
    }, 'highlights')
    h.ok(has(found.keyword, 'extern'), 'expected extern to be a keyword')
    h.ok(has(found.keyword, 'load'), 'expected load to be a keyword')
    h.ok(has(found.keyword, 'unsafe'), 'expected unsafe to be a keyword')
    h.ok(has(found['string.special'], '"m"'), 'expected the extern library to be a special string')
    h.ok(has(found['function'], 'cos'), 'expected cos to be a function')
    h.ok(has(found['function'], 'zlibVersion'), 'expected zlibVersion to be a function')
    h.ok(has(found['variable.parameter'], 'x'), 'expected the extern parameter to be a parameter')
    h.ok(has(found['type.builtin'], 'f64'), 'expected f64 to be a builtin type')
    h.ok(has(found['type.builtin'], 'cstring'), 'expected cstring to be a builtin type')
  end)

  h.it('highlights interface parameter markers', function()
    local delimiters = captures({
      'interface I {',
      '  f(?x: f64): void;',
      '  g(...?rest: f64): void;',
      '}',
    }, 'highlights')['punctuation.delimiter']
    local markers = 0
    for _, text in ipairs(delimiters or {}) do
      if text == '?' then
        markers = markers + 1
      end
    end
    h.ok(markers >= 2, 'expected both interface parameter markers to be delimiters, got ' .. markers)
  end)
end)

h.run()
