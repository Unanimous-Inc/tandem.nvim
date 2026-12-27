local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root
local FISH = vim.fn.exepath('fish')

local function run_fmt(env, stdin)
  local child = { PATH = '/usr/bin:/bin', HOME = vim.env.HOME }
  for key, value in pairs(env or {}) do
    child[key] = value
  end
  return vim.system({ FISH, root .. '/bin/tdm-fmt' }, {
    env = child,
    clear_env = true,
    stdin = stdin or 'fn main(): void {}\n',
    text = true,
  }):wait()
end

local function fake_compiler(path, body)
  return helpers.executable(path, body)
end

h.describe('bin/tdm-fmt', function()
  h.it('reports a missing tandem binary', function()
    local result = run_fmt({ TANDEM_BIN = '/nonexistent/tandem' })
    h.equal(result.code, 2)
    h.contains(result.stderr, 'tdm-fmt: tandem binary not executable: /nonexistent/tandem')
    h.equal(result.stdout, '')
  end)

  h.it('reports a non-executable tandem binary', function()
    helpers.with_tempdir(function(dir)
      local bin = helpers.write(dir .. '/tandem', '#!/bin/sh\nexit 0\n')
      local result = run_fmt({ TANDEM_BIN = bin })
      h.equal(result.code, 2)
      h.contains(result.stderr, 'tdm-fmt: tandem binary not executable: ' .. bin)
    end)
  end)

  h.it('reports a directory as a tandem binary', function()
    helpers.with_tempdir(function(dir)
      local result = run_fmt({ TANDEM_BIN = dir })
      h.equal(result.code, 2)
      h.contains(result.stderr, 'tdm-fmt: tandem binary not executable: ' .. dir)
    end)
  end)

  h.it('fails when the temp directory cannot create a scratch file', function()
    local result = run_fmt({ TANDEM_BIN = '/bin/true', TMPDIR = '/nonexistent' })
    h.equal(result.code, 2)
    h.contains(result.stderr, 'tdm-fmt: cannot create a scratch file')
    h.equal(result.stdout, '')
  end)
end)

h.run()
