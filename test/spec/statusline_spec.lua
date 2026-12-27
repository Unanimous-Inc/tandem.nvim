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

local function with_compat(name, impl, fn)
  local compat = require('tandem.compat')
  local original = compat[name]
  compat[name] = impl
  local ok, err = xpcall(fn, debug.traceback)
  compat[name] = original
  if not ok then
    error(err, 0)
  end
end

local function fake_tools(dir)
  local compiler = helpers.executable(dir .. '/tandem', '#!/bin/sh\nexit 0\n')
  local formatter = helpers.executable(dir .. '/tdm-fmt', '#!/bin/sh\ncat\n')
  return compiler, formatter
end

h.describe('tandem.statusline', function()
  h.it('returns an empty string for a non-Tandem buffer', function()
    helpers.with_tempdir(function(dir)
      local path = helpers.write(dir .. '/notes.txt', { 'not tandem' })
      helpers.open(path)
      h.equal(require('tandem').statusline(), '')
    end)
  end)
end)

h.run()
