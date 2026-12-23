-- Report what the Tandem plugin actually turned on for the current buffer,
-- then quit. Run by scripts/verify.fish inside a headless Neovim.

local buf = vim.api.nvim_get_current_buf()
local path = vim.api.nvim_buf_get_name(buf)
local filetype = vim.bo[buf].filetype

local report = {
  'file:        ' .. path,
  'filetype:    ' .. filetype,
  'commentstring: ' .. vim.bo[buf].commentstring,
  'shiftwidth:  ' .. tostring(vim.bo[buf].shiftwidth),
  'tabstop:     ' .. tostring(vim.bo[buf].tabstop),
  'expandtab:   ' .. tostring(vim.bo[buf].expandtab),
  'formatprg:   ' .. tostring(vim.bo[buf].formatprg),
  'foldexpr:    ' .. tostring(vim.wo[buf].foldexpr),
}

local language = vim.treesitter.language.get_lang(filetype)
report[#report + 1] = 'language:    ' .. tostring(language)

local ok, parser = pcall(vim.treesitter.get_parser, buf, 'tandem')
if ok and parser then
  local trees = parser:parse()
  local root = trees[1]:root()
  report[#report + 1] = 'parser:      active (' .. parser:lang() .. ')'
  report[#report + 1] = 'root node:   ' .. root:type() .. ' (' .. tostring(root:named_child_count()) .. ' named children)'
  report[#report + 1] = 'has_error:   ' .. tostring(root:has_error())

  for _, name in ipairs({ 'highlights', 'folds', 'injections' }) do
    local query_ok, err = pcall(vim.treesitter.query.get, 'tandem', name)
    report[#report + 1] = string.format('query %-11s %s', name .. ':', query_ok and 'loaded' or ('MISSING: ' .. tostring(err)))
  end

  -- A highlight check that does not depend on a colorscheme: run the query and
  -- count the captures it produces, and name the first few.
  local highlight_ok, query = pcall(vim.treesitter.query.get, 'tandem', 'highlights')
  if highlight_ok and query then
    local seen = {}
    local total = 0
    local last_row, last_col = 0, 0
    local iter = query:iter_captures(root, buf, 0, -1)
    for id, node in iter do
      local name = query.captures[id]
      seen[name] = (seen[name] or 0) + 1
      total = total + 1
      if node:start() > last_row then
        last_row = node:start()
      end
    end
    report[#report + 1] = 'captures:    ' .. total
    local names = {}
    for name, count in pairs(seen) do
      names[#names + 1] = string.format('%s=%d', name, count)
    end
    table.sort(names)
    report[#report + 1] = 'capture set: ' .. table.concat(names, ' ')
  end
else
  report[#report + 1] = 'parser:      MISSING (' .. tostring(parser) .. ')'
end

local clients = vim.lsp.get_clients({ bufnr = buf })
if #clients == 0 then
  report[#report + 1] = 'lsp:         offline'
else
  for _, client in ipairs(clients) do
    report[#report + 1] = 'lsp:         ' .. client.name .. ' (id ' .. client.id .. ')'
  end
  -- Give the server a moment to publish diagnostics for the open buffer.
  vim.wait(1500, function()
    return #vim.diagnostic.get(buf) > 0
  end, 50)
  local diagnostics = vim.diagnostic.get(buf)
  report[#report + 1] = 'diagnostics: ' .. (#diagnostics == 0 and 'none' or '')
  for _, diagnostic in ipairs(diagnostics) do
    report[#report + 1] = string.format(
      '  %d:%d %s %s',
      diagnostic.lnum + 1,
      diagnostic.col + 1,
      diagnostic.severity == 2 and 'warning' or 'error',
      diagnostic.message
    )
  end
end

print(table.concat(report, '\n'))
vim.cmd('qa!')
