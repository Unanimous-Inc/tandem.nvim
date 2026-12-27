-- A tiny test harness for the headless suite: no busted, no luarocks.
--
-- Each spec file requires this module, registers cases with describe/it, and
-- ends with harness.run(). run() prints TAP-ish lines and exits the Neovim
-- process with status 0 when every case passed and 1 otherwise.

local M = {}

local cases = {}
local suite = nil

local SKIP_PREFIX = '__TANDEM_SKIP__:'

function M.describe(name, fn)
  local previous = suite
  suite = previous and (previous .. ' ' .. name) or name
  local ok, err = pcall(fn)
  suite = previous
  if not ok then
    error(err, 0)
  end
end

function M.it(name, fn)
  cases[#cases + 1] = {
    name = suite and (suite .. ': ' .. name) or name,
    fn = fn,
  }
end

function M.skip(reason)
  error(SKIP_PREFIX .. (reason or 'skipped'), 0)
end

local function fail(message)
  error(message, 2)
end

function M.ok(value, message)
  if not value then
    fail(message or ('expected a truthy value, got ' .. vim.inspect(value)))
  end
end

function M.equal(actual, expected, message)
  if not vim.deep_equal(actual, expected) then
    fail(
      (message and (message .. ': ') or '')
        .. 'expected '
        .. vim.inspect(expected)
        .. ', got '
        .. vim.inspect(actual)
    )
  end
end

function M.contains(haystack, needle, message)
  if type(haystack) ~= 'string' or not haystack:find(needle, 1, true) then
    fail(
      (message and (message .. ': ') or '')
        .. 'expected to find '
        .. vim.inspect(needle)
        .. ' in '
        .. vim.inspect(haystack)
    )
  end
end

function M.matches(value, pattern, message)
  if type(value) ~= 'string' or not value:match(pattern) then
    fail(
      (message and (message .. ': ') or '')
        .. 'expected '
        .. vim.inspect(value)
        .. ' to match '
        .. vim.inspect(pattern)
    )
  end
end

function M.fails(fn, pattern, message)
  local ok, err = pcall(fn)
  if ok then
    fail(message or 'expected the call to fail, but it succeeded')
  end
  if pattern and not tostring(err):match(pattern) then
    fail(
      (message and (message .. ': ') or '')
        .. 'expected error matching '
        .. vim.inspect(pattern)
        .. ', got '
        .. vim.inspect(tostring(err))
    )
  end
  return tostring(err)
end

function M.run()
  local passed, failed, skipped = 0, 0, 0
  for _, case in ipairs(cases) do
    local ok, err = xpcall(case.fn, debug.traceback)
    if ok then
      passed = passed + 1
      io.stdout:write('ok - ' .. case.name .. '\n')
    elseif type(err) == 'string' and err:sub(1, #SKIP_PREFIX) == SKIP_PREFIX then
      skipped = skipped + 1
      io.stdout:write('ok - ' .. case.name .. ' # SKIP ' .. err:sub(#SKIP_PREFIX + 1) .. '\n')
    else
      failed = failed + 1
      io.stdout:write('not ok - ' .. case.name .. '\n')
      io.stdout:write('  ' .. tostring(err):gsub('\n', '\n  ') .. '\n')
    end
  end
  io.stdout:write(string.format('# %d passed, %d failed, %d skipped\n', passed, failed, skipped))
  io.stdout:flush()
  vim.cmd(failed == 0 and 'qa!' or 'cq')
end

function M.run_file(path)
  local ok, err = xpcall(function()
    dofile(path)
  end, debug.traceback)
  if not ok then
    io.stdout:write('not ok - ' .. path .. ' failed to load\n')
    io.stdout:write('  ' .. tostring(err):gsub('\n', '\n  ') .. '\n')
    io.stdout:flush()
    vim.cmd('cq')
  end
end

return M
