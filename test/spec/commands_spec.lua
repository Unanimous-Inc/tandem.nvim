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

local function with_env(vars, fn)
  local saved = {}
  for key, value in pairs(vars) do
    saved[key] = vim.env[key]
    vim.env[key] = value
  end
  local ok, err = xpcall(fn, debug.traceback)
  for key, _ in pairs(saved) do
    vim.env[key] = saved[key]
  end
  if not ok then
    error(err, 0)
  end
end

h.describe('user commands', function()
  h.it('loads the plugin and defines :TandemFormat and :TandemInfo', function()
    h.equal(vim.g.loaded_tandem_nvim, true)
    h.equal(vim.fn.exists(':TandemFormat'), 2)
    h.equal(vim.fn.exists(':TandemInfo'), 2)
  end)

  h.it(':TandemInfo reports the filetype, parser, language server and formatter', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.lsp = false
        tandem.config.formatter = { 'my-fmt', '--flag' }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        vim.cmd('messages clear')
        vim.cmd('TandemInfo')
        local messages = vim.fn.execute('messages')
        h.contains(messages, 'filetype=tdm')
        h.contains(messages, 'language=tandem')
        h.contains(messages, 'parser=active')
        h.contains(messages, 'lsp=off')
        h.contains(messages, 'formatter=my-fmt --flag')
      end)
    end)
  end)

  h.it(':TandemFormat formats the current buffer through the configured formatter', function()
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
        vim.cmd('TandemFormat')
        h.equal(helpers.lines(buf), { 'const x: number = 1;' })
      end)
    end)
  end)

  h.it(':TandemFormat accepts a range and formats only those lines', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local formatter = helpers.executable(dir .. '/fmt', "#!/bin/sh\nsed 's/^/X/'\n")
        tandem.config.formatter = { formatter }
        local path = helpers.write(dir .. '/sample.tdm', { 'one', 'two', 'three' })
        local buf = helpers.open(path)
        vim.cmd('2,3TandemFormat')
        h.equal(helpers.lines(buf), { 'one', 'Xtwo', 'Xthree' })
      end)
    end)
  end)

  h.it(':TandemInfo reports the compiler and formatter source', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.lsp = false
        tandem.config.compiler = '/opt/tandem/bin/tandem'
        tandem.config.formatter = { 'my-fmt', '--flag' }
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        helpers.open(path)
        vim.cmd('messages clear')
        vim.cmd('TandemInfo')
        local messages = vim.fn.execute('messages')
        h.contains(messages, 'compiler=/opt/tandem/bin/tandem')
        h.contains(messages, 'formatter_source=from setup()')
        h.contains(messages, 'lsp_command=off')
      end)
    end)
  end)

  h.it(':TandemInfo reports a missing compiler', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        local empty = dir .. '/empty'
        vim.fn.mkdir(empty, 'p')
        tandem.config.lsp = false
        tandem.config.compiler = nil
        tandem.config.formatter = nil
        vim.g.tandem_bin = nil
        with_env({ HOME = dir, PATH = empty, TANDEM_BIN = '' }, function()
          local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
          helpers.open(path)
          vim.cmd('messages clear')
          vim.cmd('TandemInfo')
          local messages = vim.fn.execute('messages')
          h.contains(messages, 'compiler=missing')
          h.contains(messages, 'formatter_source=bundled with the plugin')
        end)
      end)
    end)
  end)

  h.it('tandem.info() returns the fields and info_string formats them', function()
    with_config(function()
      local tandem = require('tandem')
      tandem.config.lsp = false
      tandem.config.compiler = '/opt/tandem'
      tandem.config.formatter = { 'my-fmt' }
      local info = tandem.info()
      h.equal(info.filetype, vim.bo.filetype)
      h.equal(info.language, 'tandem')
      h.equal(info.lsp, 'off')
      h.equal(info.lsp_command, 'off')
      h.equal(info.formatter, 'my-fmt')
      h.equal(info.formatter_source, 'from setup()')
      h.equal(info.compiler, '/opt/tandem')
      local text = tandem.info_string()
      h.contains(text, 'compiler=/opt/tandem')
      h.contains(text, 'formatter_source=from setup()')
    end)
  end)

  h.it('tandem.info() reports the configured language server command', function()
    with_config(function()
      local tandem = require('tandem')
      tandem.config.lsp = true
      tandem.config.lsp_command = { 'node', '/tmp/tdm-lsp.mjs' }
      local info = tandem.info()
      h.equal(info.lsp_command, 'node /tmp/tdm-lsp.mjs')
      h.equal(info.lsp, 'not started')
    end)
  end)

  h.it('tandem.lsp_command() accepts a path string from setup()', function()
    with_config(function()
      local tandem = require('tandem')
      tandem.config.lsp_command = '/opt/tdm-lsp'
      h.equal(tandem.lsp_command(), { '/opt/tdm-lsp' })
    end)
  end)

  h.it('tandem.info() reports string formatter and lsp commands', function()
    with_config(function()
      local tandem = require('tandem')
      tandem.config.lsp = true
      tandem.config.formatter = '/opt/tdm-fmt'
      tandem.config.lsp_command = '/opt/tdm-lsp'
      local info = tandem.info()
      h.equal(info.formatter, '/opt/tdm-fmt')
      h.equal(info.lsp_command, '/opt/tdm-lsp')
      local text = tandem.info_string()
      h.contains(text, 'formatter=/opt/tdm-fmt')
      h.contains(text, 'lsp_command=/opt/tdm-lsp')
    end)
  end)

  h.it(':TandemInfo reports the formatter from $TANDEM_FMT', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.config.lsp = false
        tandem.config.formatter = nil
        with_env({ TANDEM_FMT = '/opt/tdm-fmt' }, function()
          local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
          helpers.open(path)
          vim.cmd('messages clear')
          vim.cmd('TandemInfo')
          local messages = vim.fn.execute('messages')
          h.contains(messages, 'formatter=/opt/tdm-fmt')
          h.contains(messages, 'formatter_source=from $TANDEM_FMT')
        end)
      end)
    end)
  end)
end)

h.run()
