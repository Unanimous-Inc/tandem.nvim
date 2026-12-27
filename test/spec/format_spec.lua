local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root

local function with_config(fn)
  local tandem = require('tandem')
  local saved = vim.deepcopy(tandem.config)
  local saved_path = vim.env.PATH
  local saved_fmt = vim.env.TANDEM_FMT
  local ok, err = xpcall(fn, debug.traceback)
  tandem.config = saved
  vim.env.PATH = saved_path
  vim.env.TANDEM_FMT = saved_fmt
  if not ok then
    error(err, 0)
  end
end

h.describe('formatter discovery', function()
  h.it('falls back to the bundled tdm-fmt when nothing else is configured', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.formatter = nil
        vim.env.TANDEM_FMT = nil
        vim.env.PATH = dir
        h.equal(tandem.formatter_command(), { root .. '/bin/tdm-fmt' })
        h.equal(tandem.formatter_source(), 'bundled with the plugin')
      end)
    end)
  end)

  h.it('prefers tdm-fmt on $PATH', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.formatter = nil
        vim.env.TANDEM_FMT = nil
        helpers.executable(dir .. '/tdm-fmt', '#!/bin/sh\ncat\n')
        vim.env.PATH = dir
        h.equal(tandem.formatter_command(), { 'tdm-fmt' })
        h.equal(tandem.formatter_source(), 'on $PATH')
      end)
    end)
  end)

  h.it('prefers $TANDEM_FMT over $PATH', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.formatter = nil
        helpers.executable(dir .. '/tdm-fmt', '#!/bin/sh\ncat\n')
        vim.env.PATH = dir
        vim.env.TANDEM_FMT = dir .. '/custom-fmt'
        h.equal(tandem.formatter_command(), { dir .. '/custom-fmt' })
        h.equal(tandem.formatter_source(), 'from $TANDEM_FMT')
      end)
    end)
  end)

  h.it('prefers setup() over everything else', function()
    with_config(function()
      local tandem = require('tandem')
      tandem.config.formatter = { 'my-fmt', '--check' }
      vim.env.TANDEM_FMT = '/ignored'
      h.equal(tandem.formatter_command(), { 'my-fmt', '--check' })
      h.equal(tandem.formatter_source(), 'from setup()')
      h.equal(tandem.formatter_command_string(), 'my-fmt --check')
    end)
  end)

  h.it('accepts a formatter path string from setup()', function()
    with_config(function()
      local tandem = require('tandem')
      tandem.config.formatter = '/opt/tandem/bin/tdm-fmt'
      h.equal(tandem.formatter_command(), { '/opt/tandem/bin/tdm-fmt' })
    end)
  end)

  h.it('reports a formatter path string as coming from setup()', function()
    with_config(function()
      local tandem = require('tandem')
      tandem.config.formatter = '/opt/tandem/bin/tdm-fmt'
      h.equal(tandem.formatter_source(), 'from setup()')
    end)
  end)

  h.it('formats a formatter path string as a command line', function()
    with_config(function()
      local tandem = require('tandem')
      tandem.config.formatter = '/opt/tandem/bin/tdm-fmt'
      h.equal(tandem.formatter_command_string(), '/opt/tandem/bin/tdm-fmt')
    end)
  end)

  h.it('treats an empty formatter string as unset', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.formatter = ''
        vim.env.TANDEM_FMT = nil
        vim.env.PATH = dir
        h.equal(tandem.formatter_command(), { root .. '/bin/tdm-fmt' })
        h.equal(tandem.formatter_source(), 'bundled with the plugin')
      end)
    end)
  end)
end)

h.describe('conform registration', function()
  h.it('registers a formatter path string with conform', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(dir .. '/fmt', '#!/bin/sh\ncat\n')
        tandem.config.lsp = false
        tandem.config.formatter = formatter
        local saved = package.loaded.conform
        package.loaded.conform = { formatters = {} }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        local ok, err = pcall(helpers.open, path)
        local registered = package.loaded.conform.formatters.tandem
        package.loaded.conform = saved
        if not ok then
          error(err, 0)
        end
        h.ok(registered ~= nil, 'expected conform.formatters.tandem')
        h.equal(registered.command, formatter)
        h.equal(registered.args, {})
        h.equal(registered.stdin, true)
      end)
    end)
  end)
end)

h.describe('format_buffer', function()
  h.it('replaces the buffer with the formatter output and keeps the cursor', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(
          dir .. '/fmt',
          '#!/bin/sh\ncat >/dev/null\nprintf "fn main(): void {\\n  return;\\n}\\n"\n'
        )
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void { return; }' })
        local buf = helpers.open(path)
        vim.api.nvim_win_set_cursor(0, { 1, 4 })
        h.equal(tandem.format_buffer(buf), true)
        h.equal(helpers.lines(buf), { 'fn main(): void {', '  return;', '}' })
        h.equal(vim.api.nvim_win_get_cursor(0), { 1, 4 })
      end)
    end)
  end)

  h.it('formats with a formatter path string from setup()', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(
          dir .. '/fmt',
          '#!/bin/sh\ncat >/dev/null\nprintf "const x: number = 1;\\n"\n'
        )
        tandem.config.formatter = formatter
        local path = helpers.write(dir .. '/sample.tdm', { 'const   x:number=1;' })
        local buf = helpers.open(path)
        h.equal(tandem.format_buffer(buf), true)
        h.equal(helpers.lines(buf), { 'const x: number = 1;' })
      end)
    end)
  end)

  h.it('leaves the buffer alone and reports the exit code when the formatter fails', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(dir .. '/fmt', '#!/bin/sh\nexit 3\n')
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void { return; }' })
        local buf = helpers.open(path)
        local messages = {}
        local original_notify = vim.notify
        vim.notify = function(message, level)
          messages[#messages + 1] = { message = message, level = level }
        end
        local ok, result = pcall(tandem.format_buffer, buf)
        vim.notify = original_notify
        h.ok(ok, 'format_buffer raised: ' .. tostring(result))
        h.equal(result, false)
        h.equal(helpers.lines(buf), { 'fn main(): void { return; }' })
        h.equal(#messages, 1)
        h.contains(messages[1].message, 'tdm-fmt exited 3')
        h.equal(messages[1].level, vim.log.levels.ERROR)
      end)
    end)
  end)

  h.it('formats the current buffer through format_expr and reports handled', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(
          dir .. '/fmt',
          '#!/bin/sh\ncat >/dev/null\nprintf "const x: number = 1;\\n"\n'
        )
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'const   x:number=1;' })
        local buf = helpers.open(path)
        h.equal(tandem.format_expr(), 0)
        h.equal(helpers.lines(buf), { 'const x: number = 1;' })
      end)
    end)
  end)

  h.it('does not fall back to internal reflow when the formatter handles the line', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(dir .. '/fmt', '#!/bin/sh\ncat\n')
        tandem.config.formatter = { formatter }
        local long = 'const message: string = "' .. string.rep('word ', 40) .. '";'
        local path = helpers.write(dir .. '/sample.tdm', { long })
        local buf = helpers.open(path)
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        vim.cmd('normal! gqq')
        h.equal(helpers.lines(buf), { long })
      end)
    end)
  end)

  h.it('formats only the requested range', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(dir .. '/fmt', "#!/bin/sh\nsed 's/^/X/'\n")
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'one', 'two', 'three' })
        local buf = helpers.open(path)
        h.equal(tandem.format_buffer(buf, 2, 3), true)
        h.equal(helpers.lines(buf), { 'one', 'Xtwo', 'Xthree' })
      end)
    end)
  end)

  h.it('formats only the range gq passes', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(dir .. '/fmt', "#!/bin/sh\nsed 's/^/X/'\n")
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'one', 'two', 'three' })
        local buf = helpers.open(path)
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
        vim.cmd('normal! gq2G')
        h.equal(helpers.lines(buf), { 'Xone', 'Xtwo', 'three' })
      end)
    end)
  end)

  h.it('keeps a leading blank line from the formatter', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(
          dir .. '/fmt',
          '#!/bin/sh\ncat >/dev/null\nprintf "\\nfn f(): void {\\n}\\n"\n'
        )
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn f(): void {}' })
        local buf = helpers.open(path)
        h.equal(tandem.format_buffer(buf), true)
        h.equal(helpers.lines(buf), { '', 'fn f(): void {', '}' })
      end)
    end)
  end)

  h.it('leaves the cursor alone when formatting another buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(dir .. '/fmt', '#!/bin/sh\ncat\n')
        tandem.config.formatter = { formatter }
        local first = helpers.write(dir .. '/first.tdm', { 'one', 'two', 'three' })
        local second = helpers.write(dir .. '/second.tdm', { 'four', 'five' })
        local buf = helpers.open(first)
        vim.api.nvim_win_set_cursor(0, { 2, 1 })
        local other = vim.fn.bufadd(second)
        vim.fn.bufload(other)
        h.equal(tandem.format_buffer(other), true)
        h.equal(vim.api.nvim_win_get_cursor(0), { 2, 1 })
        h.equal(vim.api.nvim_get_current_buf(), buf)
      end)
    end)
  end)

  h.it('refuses to format an unmodifiable buffer', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(dir .. '/fmt', "#!/bin/sh\nsed 's/^/X/'\n")
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'one' })
        local buf = helpers.open(path)
        vim.bo[buf].modifiable = false
        local messages = {}
        local original_notify = vim.notify
        vim.notify = function(message, level)
          messages[#messages + 1] = { message = message, level = level }
        end
        local ok, result = pcall(tandem.format_buffer, buf)
        vim.notify = original_notify
        h.ok(ok, 'format_buffer raised: ' .. tostring(result))
        h.equal(result, false)
        h.equal(helpers.lines(buf), { 'one' })
        h.equal(#messages, 1)
        h.contains(messages[1].message, 'not modifiable')
        h.equal(messages[1].level, vim.log.levels.ERROR)
      end)
    end)
  end)

  h.it('formats through the real tdm-fmt and tandem compiler when present', function()
    if vim.fn.executable('tandem') ~= 1 then
      h.skip('no tandem binary on $PATH')
    end
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.formatter = { root .. '/bin/tdm-fmt' }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn f(): number { return 1; }' })
        local buf = helpers.open(path)
        h.equal(tandem.format_buffer(buf), true)
        h.equal(helpers.lines(buf), { 'fn f(): number {', '  return 1;', '}' })
      end)
    end)
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.formatter = { root .. '/bin/tdm-fmt' }
        local path = helpers.write(dir .. '/sample.tdm', {
          'fn a(): number { return 1; }',
          'fn b(): number { return 2; }',
          'fn c(): number { return 3; }',
        })
        local buf = helpers.open(path)
        h.equal(tandem.format_buffer(buf, 1, 2), true)
        h.equal(helpers.lines(buf), {
          'fn a(): number {',
          '  return 1;',
          '}',
          'fn b(): number {',
          '  return 2;',
          '}',
          'fn c(): number { return 3; }',
        })
      end)
    end)
  end)

  h.it('leaves an already-formatted buffer unmodified', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(dir .. '/fmt', '#!/bin/sh\ncat\n')
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'const x: number = 1;' })
        local buf = helpers.open(path)
        vim.bo[buf].modified = false
        local tick = vim.api.nvim_buf_get_changedtick(buf)
        h.equal(tandem.format_buffer(buf), true)
        h.equal(vim.bo[buf].modified, false)
        h.equal(vim.api.nvim_buf_get_changedtick(buf), tick)
        h.equal(helpers.lines(buf), { 'const x: number = 1;' })
      end)
    end)
  end)

  h.it('reports a missing formatter instead of raising', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local missing = dir .. '/missing-fmt'
        tandem.config.formatter = { missing }
        local path = helpers.write(dir .. '/sample.tdm', { 'const x: number = 1;' })
        local buf = helpers.open(path)
        local messages = {}
        local original_notify = vim.notify
        vim.notify = function(message, level)
          messages[#messages + 1] = { message = message, level = level }
        end
        local ok, result = pcall(tandem.format_buffer, buf)
        vim.notify = original_notify
        h.ok(ok, 'format_buffer raised: ' .. tostring(result))
        h.equal(result, false)
        h.equal(helpers.lines(buf), { 'const x: number = 1;' })
        h.equal(#messages, 1)
        h.contains(messages[1].message, 'formatter not executable: ' .. missing)
        h.equal(messages[1].level, vim.log.levels.ERROR)
      end)
    end)
  end)

  h.it('reports an empty formatter command list', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.formatter = {}
        local path = helpers.write(dir .. '/sample.tdm', { 'const x: number = 1;' })
        local buf = helpers.open(path)
        local messages = {}
        local original_notify = vim.notify
        vim.notify = function(message, level)
          messages[#messages + 1] = { message = message, level = level }
        end
        local ok, result = pcall(tandem.format_buffer, buf)
        vim.notify = original_notify
        h.ok(ok, 'format_buffer raised: ' .. tostring(result))
        h.equal(result, false)
        h.equal(#messages, 1)
        h.contains(messages[1].message, 'formatter not executable:')
        h.equal(messages[1].level, vim.log.levels.ERROR)
      end)
    end)
  end)

  h.it('reports a formatter that produces no output', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(dir .. '/fmt', '#!/bin/sh\ncat >/dev/null\nexit 0\n')
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'const x: number = 1;' })
        local buf = helpers.open(path)
        local messages = {}
        local original_notify = vim.notify
        vim.notify = function(message, level)
          messages[#messages + 1] = { message = message, level = level }
        end
        local ok, result = pcall(tandem.format_buffer, buf)
        vim.notify = original_notify
        h.ok(ok, 'format_buffer raised: ' .. tostring(result))
        h.equal(result, false)
        h.equal(helpers.lines(buf), { 'const x: number = 1;' })
        h.equal(#messages, 1)
        h.contains(messages[1].message, 'formatter produced no output')
        h.equal(messages[1].level, vim.log.levels.ERROR)
      end)
    end)
  end)

  h.it('reports a formatter command that cannot be spawned', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(dir .. '/fmt', '#!/bin/sh\ncat\n')
        tandem.config.formatter = { formatter, {} }
        local path = helpers.write(dir .. '/sample.tdm', { 'const x: number = 1;' })
        local buf = helpers.open(path)
        local messages = {}
        local original_notify = vim.notify
        vim.notify = function(message, level)
          messages[#messages + 1] = { message = message, level = level }
        end
        local ok, result = pcall(tandem.format_buffer, buf)
        vim.notify = original_notify
        h.ok(ok, 'format_buffer raised: ' .. tostring(result))
        h.equal(result, false)
        h.equal(helpers.lines(buf), { 'const x: number = 1;' })
        h.equal(#messages, 1)
        h.contains(messages[1].message, 'formatter failed:')
        h.equal(messages[1].level, vim.log.levels.ERROR)
      end)
    end)
  end)
end)

h.run()
