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

h.describe('tandem.setup', function()
  h.it('clears the format_on_save autocmd when disabled', function()
    with_config(function()
      helpers.with_tempdir(function(dir)
        local tandem = require('tandem')
        tandem.setup({ lsp = false })
        local path = helpers.write(dir .. '/sample.tdm', { 'fn main(): void {}' })
        local buf = helpers.open(path)
        tandem.setup({ format_on_save = true })
        local enabled = vim.api.nvim_get_autocmds({ event = 'BufWritePre', buffer = buf })
        h.ok(#enabled > 0, 'expected a BufWritePre autocmd')
        tandem.setup({ format_on_save = false })
        local disabled = vim.api.nvim_get_autocmds({ event = 'BufWritePre', buffer = buf })
        h.equal(#disabled, 0, 'expected the BufWritePre autocmd to be cleared')
      end)
    end)
  end)
end)

h.run()
