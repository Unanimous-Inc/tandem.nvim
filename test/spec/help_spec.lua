local h = require('test.harness')
local helpers = require('test.helpers')

local root = vim.g.tandem_test_root

local function doc_text()
  return helpers.read(root .. '/doc/tandem.txt')
end

-- A runtime directory holding a copy of doc/tandem.txt with its tags file, so
-- :help and :helptags see the plugin's documentation without writing tags into
-- the repository.
local function with_help(fn)
  local dir = helpers.tempdir()
  vim.fn.mkdir(dir .. '/doc', 'p')
  helpers.write(dir .. '/doc/tandem.txt', doc_text())
  vim.cmd('helptags ' .. vim.fn.fnameescape(dir .. '/doc'))
  local saved = vim.opt.runtimepath:get()
  vim.opt.runtimepath:prepend(dir)
  local ok, err = xpcall(fn, debug.traceback)
  vim.opt.runtimepath = saved
  pcall(vim.cmd, 'helpclose')
  helpers.cleanup_buffers()
  vim.fn.delete(dir, 'rf')
  if not ok then
    error(err, 0)
  end
end

local function tandem_commands()
  local names = {}
  for name in pairs(vim.api.nvim_get_commands({})) do
    if name:match('^Tandem') then
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names
end

h.describe('tandem help', function()
  h.it('opens the plugin help with :help tandem', function()
    with_help(function()
      vim.cmd('help tandem')
      local buf = vim.api.nvim_get_current_buf()
      h.contains(vim.api.nvim_buf_get_name(buf), 'doc/tandem.txt')
    end)
  end)

  h.it('jumps to a command tag with :help :TandemBuild', function()
    with_help(function()
      vim.cmd('help :TandemBuild')
      local buf = vim.api.nvim_get_current_buf()
      h.contains(vim.api.nvim_buf_get_name(buf), 'doc/tandem.txt')
      local line = vim.api.nvim_get_current_line()
      h.contains(line, '*:TandemBuild*')
    end)
  end)

  h.it('gives every :Tandem command a help tag', function()
    local text = doc_text()
    local missing = {}
    for _, name in ipairs(tandem_commands()) do
      if not text:find('*:' .. name .. '*', 1, true) then
        missing[#missing + 1] = name
      end
    end
    h.equal(missing, {}, 'commands without a help tag: ' .. table.concat(missing, ', '))
  end)

  h.it('resolves every :Tandem command tag from :help', function()
    with_help(function()
      for _, name in ipairs(tandem_commands()) do
        vim.cmd('help :' .. name)
        local line = vim.api.nvim_get_current_line()
        h.contains(line, '*:' .. name .. '*', 'help for :' .. name)
      end
    end)
  end)

  h.it('names every module function in the help file', function()
    local tandem = require('tandem')
    local text = doc_text()
    local missing = {}
    for key, value in pairs(tandem) do
      if type(value) == 'function' and not text:find('tandem.' .. key, 1, true) then
        missing[#missing + 1] = key
      end
    end
    table.sort(missing)
    h.equal(missing, {}, 'functions not in the help file: ' .. table.concat(missing, ', '))
  end)

  h.it('describes every setup option in the help file', function()
    local tandem = require('tandem')
    local text = doc_text()
    local missing = {}
    for key in pairs(tandem.config) do
      if not text:find('`' .. key .. '`', 1, true) then
        missing[#missing + 1] = key
      end
    end
    table.sort(missing)
    h.equal(missing, {}, 'options not in the help file: ' .. table.concat(missing, ', '))
  end)

  h.it('tags the setup function and the REPL session', function()
    local text = doc_text()
    for _, tag in ipairs({
      '*tandem*',
      '*tandem.nvim*',
      '*tandem.setup()*',
      '*tandem-options*',
      '*:TandemRepl*',
      '*:TandemReplSend*',
      '*:TandemReplStop*',
    }) do
      h.ok(text:find(tag, 1, true), 'missing tag ' .. tag)
    end
  end)

  h.it('builds the tags without a duplicate', function()
    with_help(function()
      local tags = helpers.read(vim.fn.expand(vim.opt.runtimepath:get()[1] .. '/doc/tags'))
      h.ok(tags:find('\ttandem.txt\t', 1, true), 'expected the tags file to name tandem.txt')
    end)
  end)

end)

h.run()
