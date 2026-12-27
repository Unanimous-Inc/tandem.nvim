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

  h.it('formats through the compiler and removes the scratch file', function()
    helpers.with_tempdir(function(dir)
      local tmp = dir .. '/tmp'
      vim.fn.mkdir(tmp, 'p')
      local bin = fake_compiler(
        dir .. '/tandem',
        '#!/bin/sh\nprintf "fn main(): void {\\n  return;\\n}\\n" > "$2"\n'
      )
      local result = run_fmt({ TANDEM_BIN = bin, TMPDIR = tmp }, 'fn main(): void { return; }\n')
      h.equal(result.code, 0, 'tdm-fmt failed: ' .. tostring(result.stderr))
      h.equal(result.stdout, 'fn main(): void {\n  return;\n}\n')
      local leftovers = vim.fn.glob(tmp .. '/tdm-fmt.*', true, true)
      h.equal(#leftovers, 0, 'expected no scratch files left: ' .. vim.inspect(leftovers))
    end)
  end)

  h.it('exits with the compiler status and removes the scratch file on failure', function()
    helpers.with_tempdir(function(dir)
      local tmp = dir .. '/tmp'
      vim.fn.mkdir(tmp, 'p')
      local bin = fake_compiler(dir .. '/tandem', '#!/bin/sh\nexit 3\n')
      local result = run_fmt({ TANDEM_BIN = bin, TMPDIR = tmp })
      h.equal(result.code, 3)
      h.equal(result.stdout, '')
      local leftovers = vim.fn.glob(tmp .. '/tdm-fmt.*', true, true)
      h.equal(#leftovers, 0, 'expected no scratch files left: ' .. vim.inspect(leftovers))
    end)
  end)

  h.it('finds tandem on $PATH when TANDEM_BIN is not set', function()
    helpers.with_tempdir(function(dir)
      local bin = dir .. '/bin'
      vim.fn.mkdir(bin, 'p')
      fake_compiler(bin .. '/tandem', '#!/bin/sh\nprintf "from path\\n" > "$2"\n')
      local result = run_fmt({ PATH = bin .. ':/usr/bin:/bin', HOME = dir })
      h.equal(result.code, 0, 'tdm-fmt failed: ' .. tostring(result.stderr))
      h.equal(result.stdout, 'from path\n')
    end)
  end)

  h.it('finds tandem in the .capy checkout when TANDEM_BIN and $PATH have none', function()
    helpers.with_tempdir(function(dir)
      local home = dir .. '/home'
      fake_compiler(
        home .. '/.capy/projects/tandem/tandem/bin/tandem',
        '#!/bin/sh\nprintf "from capy\\n" > "$2"\n'
      )
      local result = run_fmt({ PATH = '/usr/bin:/bin', HOME = home })
      h.equal(result.code, 0, 'tdm-fmt failed: ' .. tostring(result.stderr))
      h.equal(result.stdout, 'from capy\n')
    end)
  end)
end)

h.run()
