-- Indentation for Tandem.
--
-- Tandem's layout is bracket-driven: a block, a literal, an argument list and a
-- parameter list all open with a bracket and close with one, every statement
-- ends with `;`, and the canonical indent is two spaces per level. The indent
-- of a line is the bracket depth before it, with one level taken off when the
-- line itself starts by closing a bracket.
--
-- The depth is tracked from the top of the buffer rather than derived from the
-- previous line's indent, so a line that closes one block and opens another
-- (`} else {`, `} catch (e) {`) still leaves the next line one level deeper.

local M = {}

M.expr_string = "v:lua.require'tandem.indent'.expr()"

local function strip(text)
  local out = text:gsub('//.*$', '')
  out = out:gsub('"(\\\\.|[^"\\])*"', '""')
  out = out:gsub("'(\\\\.|[^'\\])*'", "''")
  out = out:gsub('`[^`]*`', '``')
  return out
end

local function delta(text)
  local opens = select(2, text:gsub('[%{%(%[]', ''))
  local closes = select(2, text:gsub('[%}%)%]]', ''))
  return opens - closes
end

function M.compute(lines, lnum, shiftwidth)
  local step = shiftwidth
  if not step or step <= 0 then
    step = 2
  end
  if not lnum or lnum <= 1 then
    return 0
  end
  if lnum > #lines then
    lnum = #lines
  end
  local depth = 0
  for i = 1, lnum - 1 do
    depth = depth + delta(strip(lines[i] or ''))
  end
  local current = strip(lines[lnum] or '')
  local indent = depth
  if current:match('^%s*[%}%)%]]') then
    indent = indent - 1
  end
  if indent < 0 then
    indent = 0
  end
  return indent * step
end

function M.expr()
  local lnum = vim.v.lnum
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  return M.compute(lines, lnum, vim.fn.shiftwidth())
end

return M
