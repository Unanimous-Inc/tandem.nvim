local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root

local HEADER = {
  '; Copied from Unanimous-Inc/tandem-treesitter queries/%s.scm.',
  '; Edit it there and re-run scripts/sync-queries.fish; this copy is what Neovim loads.',
}

local function copy_repo(dir)
  local copy = dir .. '/tandem.nvim'
  local result = vim.system({ 'cp', '-r', root, copy }, { text = true }):wait()
  h.equal(result.code, 0, 'could not copy the repository: ' .. tostring(result.stderr))
  vim.fn.delete(copy .. '/.git', 'rf')
  vim.fn.delete(copy .. '/parser', 'rf')
  return copy
end

local function make_treesitter(dir)
  local grammar = dir .. '/grammar'
  vim.fn.mkdir(grammar .. '/queries', 'p')
  helpers.write(grammar .. '/queries/highlights.scm', {
    '; highlights body',
    '(foo) @bar',
  })
  helpers.write(grammar .. '/queries/folds.scm', {
    '; Copied verbatim from Unanimous-Inc/tandem-treesitter queries/folds.scm.',
    '; Edit it there and re-run scripts/sync-queries.fish; this copy is what Neovim loads.',
    '; folds body',
    '(block) @fold',
  })
  helpers.write(grammar .. '/queries/injections.scm', {
    '; injections body',
  })
  return grammar
end

local function run(copy, args, cwd)
  local command = { 'fish', copy .. '/scripts/sync-queries.fish' }
  for _, arg in ipairs(args or {}) do
    command[#command + 1] = arg
  end
  return vim.system(command, { cwd = cwd, text = true }):wait()
end

local function destination(copy, name)
  return copy .. '/queries/tandem/' .. name .. '.scm'
end

local function count_headers(text)
  local count = 0
  for line in text:gmatch('[^\n]+') do
    if line:match('^; Copied') then
      count = count + 1
    end
  end
  return count
end

local function with_env(name, value, fn)
  local saved = vim.env[name]
  vim.env[name] = value
  local ok, err = xpcall(fn, debug.traceback)
  vim.env[name] = saved
  if not ok then
    error(err, 0)
  end
end

h.describe('scripts/sync-queries.fish', function()
  h.it('syncs the three queries with one header each', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = make_treesitter(dir)
      local result = run(copy, { '--treesitter', grammar }, dir)
      h.equal(result.code, 0, 'sync failed: ' .. tostring(result.stderr))
      for _, name in ipairs({ 'highlights', 'folds', 'injections' }) do
        local text = helpers.read(destination(copy, name))
        h.equal(count_headers(text), 1, name .. ' should have one header')
        h.contains(text, string.format(HEADER[1], name))
        h.contains(text, HEADER[2])
        h.contains(text, '; ' .. name .. ' body')
      end
    end)
  end)

  h.it('is idempotent', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = make_treesitter(dir)
      h.equal(run(copy, { '--treesitter', grammar }, dir).code, 0)
      local before = {}
      for _, name in ipairs({ 'highlights', 'folds', 'injections' }) do
        before[name] = helpers.read(destination(copy, name))
      end
      h.equal(run(copy, { '--treesitter', grammar }, dir).code, 0)
      for _, name in ipairs({ 'highlights', 'folds', 'injections' }) do
        h.equal(helpers.read(destination(copy, name)), before[name], name .. ' changed on the second run')
      end
    end)
  end)

  h.it('resolves a relative --treesitter path from the caller directory', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      make_treesitter(dir)
      local result = run(copy, { '--treesitter', 'grammar' }, dir)
      h.equal(result.code, 0, 'relative path failed: ' .. tostring(result.stderr))
      h.contains(helpers.read(destination(copy, 'highlights')), '; highlights body')
    end)
  end)

  h.it('fails when a query source is missing', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = make_treesitter(dir)
      vim.fn.delete(grammar .. '/queries/injections.scm')
      local result = run(copy, { '--treesitter', grammar }, dir)
      h.equal(result.code, 1)
      h.contains(result.stderr, 'missing')
      h.contains(result.stderr, 'injections.scm')
    end)
  end)

  h.it('fails when the treesitter directory has no queries', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local empty = dir .. '/empty'
      vim.fn.mkdir(empty, 'p')
      local result = run(copy, { '--treesitter', empty }, dir)
      h.equal(result.code, 1)
      h.contains(result.stderr, 'queries')
    end)
  end)

  h.it('lets --treesitter win over TANDEM_TREESITTER', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = make_treesitter(dir)
      with_env('TANDEM_TREESITTER', dir .. '/nonexistent', function()
        local result = run(copy, { '--treesitter', grammar }, dir)
        h.equal(result.code, 0, 'flag did not win: ' .. tostring(result.stderr))
      end)
    end)
  end)

  h.it('--check reports up to date and out of date without writing', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = make_treesitter(dir)
      h.equal(run(copy, { '--treesitter', grammar }, dir).code, 0)
      local up_to_date = run(copy, { '--treesitter', grammar, '--check' }, dir)
      h.equal(up_to_date.code, 0, 'check failed: ' .. tostring(up_to_date.stderr))
      h.contains(up_to_date.stdout, 'up to date')
      local before = helpers.read(destination(copy, 'highlights'))
      helpers.write(grammar .. '/queries/highlights.scm', {
        '; changed highlights',
        '(bar) @baz',
      })
      local out_of_date = run(copy, { '--treesitter', grammar, '--check' }, dir)
      h.equal(out_of_date.code, 1)
      h.contains(out_of_date.stderr, 'out of date')
      h.equal(helpers.read(destination(copy, 'highlights')), before, '--check wrote the file')
      h.equal(run(copy, { '--treesitter', grammar }, dir).code, 0)
      h.equal(run(copy, { '--treesitter', grammar, '--check' }, dir).code, 0)
    end)
  end)

  h.it('uses TANDEM_TREESITTER when no flag is given', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = make_treesitter(dir)
      with_env('TANDEM_TREESITTER', grammar, function()
        local result = run(copy, {}, dir)
        h.equal(result.code, 0, 'env fallback failed: ' .. tostring(result.stderr))
      end)
    end)
  end)

  h.it('prints usage with --help', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = run(copy, { '--help' }, dir)
      h.equal(result.code, 0)
      h.contains(result.stdout, 'Usage: scripts/sync-queries.fish')
    end)
  end)

  h.it('fails when --treesitter has no path', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = run(copy, { '--treesitter' }, dir)
      h.equal(result.code, 2)
      h.contains(result.stderr, 'needs a path')
    end)
  end)

  h.it('rejects an unknown option', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = run(copy, { '--bogus' }, dir)
      h.equal(result.code, 2)
      h.contains(result.stderr, 'unknown option: --bogus')
    end)
  end)

  h.it('rejects a flag as the --treesitter value', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local result = run(copy, { '--treesitter', '--check' }, dir)
      h.equal(result.code, 2)
      h.contains(result.stderr, '--treesitter needs a path')
    end)
  end)

  h.it('fails when --treesitter names a missing directory', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = make_treesitter(dir)
      local missing = dir .. '/missing-grammar'
      with_env('TANDEM_TREESITTER', grammar, function()
        local result = run(copy, { '--treesitter', missing }, dir)
        h.equal(result.code, 2)
        h.contains(result.stderr, 'no such treesitter directory: ' .. missing)
      end)
    end)
  end)

  h.it('fails when it cannot create a temp file', function()
    helpers.with_tempdir(function(dir)
      local copy = copy_repo(dir)
      local grammar = make_treesitter(dir)
      with_env('TMPDIR', dir .. '/missing-tmp', function()
        local result = run(copy, { '--treesitter', grammar }, dir)
        h.equal(result.code, 1)
        h.contains(result.stderr, 'cannot create a temp file')
      end)
    end)
  end)
end)

h.run()
