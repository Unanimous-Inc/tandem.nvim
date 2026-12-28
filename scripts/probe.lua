-- Report what the Tandem plugin actually turned on for the current buffer,
-- then quit. Run by scripts/verify.fish inside a headless Neovim.
--
-- Every step is guarded: a missing parser or a language server that never
-- answers must still print what is known and still quit, because a headless
-- Neovim with a live language server client does not exit on its own.

local compat = require('tandem.compat')

local function safe(fn, ...)
  local ok, result = pcall(fn, ...)
  if ok then
    return result
  end
  return nil, tostring(result)
end

local buf = vim.api.nvim_get_current_buf()
local report = {}

local function line(format, ...)
  report[#report + 1] = string.format(format, ...)
end

line('file:          %s', vim.api.nvim_buf_get_name(buf))

local function installed(glob)
  local found = vim.fn.globpath(vim.o.runtimepath, glob, true, true)
  return found ~= nil and #found > 0
end

-- The three things an install can half-do, reported separately: a missing
-- parser, a missing query and a missing ftplugin look the same from the editor
-- and are three different fixes.
line('ftplugin:      %s', installed('ftplugin/tdm.lua') and 'loaded from ' .. vim.fn.globpath(vim.o.runtimepath, 'ftplugin/tdm.lua', true, true)[1] or 'MISSING')
line('parser file:   %s', installed('parser/tandem.*') and vim.fn.globpath(vim.o.runtimepath, 'parser/tandem.*', true, true)[1] or 'MISSING')
line('queries file:  %s', installed('queries/tandem/highlights.scm') and 'found' or 'MISSING')

local filetype = safe(function()
  return vim.bo[buf].filetype
end) or '?'
line('filetype:      %s', filetype)
line('commentstring: %s', safe(function()
  return vim.bo[buf].commentstring
end) or '?')
line('shiftwidth:    %s', safe(function()
  return vim.bo[buf].shiftwidth
end) or '?')
line('formatexpr:    %s', safe(function()
  return vim.bo[buf].formatexpr
end) or '?')
line('indentexpr:    %s', safe(function()
  return vim.bo[buf].indentexpr
end) or '?')
line('foldexpr:      %s', safe(function()
  return vim.api.nvim_get_option_value('foldexpr', { scope = 'local', win = 0 })
end) or '?')
line('foldmethod:    %s', safe(function()
  return vim.api.nvim_get_option_value('foldmethod', { scope = 'local', win = 0 })
end) or '?')
line('language:      %s', safe(function()
  return vim.treesitter.language.get_lang(filetype)
end) or '?')
line('formatter:     %s (%s)', safe(function()
  return require('tandem').formatter_command_string()
end) or '?', safe(function()
  return require('tandem').formatter_source()
end) or '?')
line('compiler:      %s', safe(function()
  return require('tandem').compiler_path()
end) or 'MISSING')
line('lsp command:   %s', safe(function()
  local tandem = require('tandem')
  if not tandem.config.lsp then
    return 'disabled'
  end
  local command = tandem.lsp_command()
  return command and table.concat(command, ' ') or 'not found'
end) or '?')

local parser = safe(function()
  return vim.treesitter.get_parser(buf, 'tandem')
end)

if parser then
  local tree = safe(function()
    return parser:parse()[1]
  end)
  local root = tree and safe(function()
    return tree:root()
  end)
  line('parser:        active')
  if root then
    line('root node:     %s (%d named children)', root:type(), root:named_child_count())
    line('has error:     %s', tostring(root:has_error()))
  end
  for _, name in ipairs({ 'highlights', 'folds', 'injections', 'textobjects' }) do
    local query, err = safe(function()
      return vim.treesitter.query.get('tandem', name)
    end)
    line('query %-9s %s', name .. ':', query and 'loaded' or ('MISSING ' .. tostring(err)))
  end
  local query = safe(function()
    return vim.treesitter.query.get('tandem', 'highlights')
  end)
  if query then
    local captures, names = 0, {}
    safe(function()
      for id, _ in query:iter_captures(root, buf, 0, -1) do
        captures = captures + 1
        local name = query.captures[id]
        names[name] = (names[name] or 0) + 1
      end
    end)
    local summary = {}
    for name, count in pairs(names) do
      summary[#summary + 1] = string.format('%s=%d', name, count)
    end
    table.sort(summary)
    line('captures:      %d', captures)
    line('capture set:   %s', table.concat(summary, ' '))
  end
else
  line('parser:        MISSING')
end

-- The language server is started from the ftplugin but attaches asynchronously,
-- so give it a moment before reporting it missing.
pcall(vim.wait, 3000, function()
  return #compat.lsp_clients({ bufnr = buf }) > 0
end, 50)

local clients = safe(function()
  return compat.lsp_clients({ bufnr = buf })
end) or {}
if #clients == 0 then
  line('lsp:           offline')
else
  pcall(vim.wait, 2000, function()
    local client = clients[1]
    return client ~= nil
      and client.server_capabilities ~= nil
      and client.server_capabilities.hoverProvider ~= nil
  end, 50)
  for _, client in ipairs(clients) do
    line('lsp:           %s (id %d)', client.name, client.id)
    local capabilities = client.server_capabilities or {}
    local names = {}
    for _, key in ipairs({
      'hoverProvider',
      'definitionProvider',
      'typeDefinitionProvider',
      'implementationProvider',
      'callHierarchyProvider',
      'typeHierarchyProvider',
      'referencesProvider',
      'documentHighlightProvider',
      'completionProvider',
      'documentLinkProvider',
      'renameProvider',
      'documentSymbolProvider',
      'workspaceSymbolProvider',
      'signatureHelpProvider',
      'inlayHintProvider',
      'semanticTokensProvider',
      'codeActionProvider',
      'documentFormattingProvider',
    }) do
      if capabilities[key] then
        names[#names + 1] = key
      end
    end
    line('lsp caps:      %s', #names > 0 and table.concat(names, ' ') or 'none')
  end
  pcall(vim.wait, 2000, function()
    return #vim.diagnostic.get(buf) > 0
  end, 50)
  local diagnostics = safe(function()
    return vim.diagnostic.get(buf)
  end) or {}
  if #diagnostics == 0 then
    line('diagnostics:   none')
  else
    line('diagnostics:   %d', #diagnostics)
    for _, diagnostic in ipairs(diagnostics) do
      line(
        '  %d:%d %s %s',
        diagnostic.lnum + 1,
        diagnostic.col + 1,
        diagnostic.severity == 2 and 'warning' or 'error',
        diagnostic.message
      )
    end
  end
end

print(table.concat(report, '\n'))
vim.cmd('qa!')
