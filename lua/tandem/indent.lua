-- Indentation for Tandem.
--
-- Tandem's layout is bracket-driven: a block, a literal, an argument list and a
-- parameter list all open with a bracket and close with one, every statement
-- ends with `;`, and the canonical indent is two spaces per level. So the
-- indent of a line is the bracket depth of the line before it, which is what
-- this computes -- with string literals, template text and comments stripped
-- first so a bracket inside one of them does not count.
--
-- A `case`/`default` label inside a switch sits one level in from the `switch`,
-- which falls out of the same rule because `case` does not open a bracket.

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
  local previous = lnum - 1
  while previous >= 1 and not (lines[previous] or ''):match('%S') do
    previous = previous - 1
  end
  if previous < 1 then
    return 0
  end
  local indent = #((lines[previous] or ''):match('^(%s*)') or '')
  local result = indent + delta(strip(lines[previous] or '')) * step
  local current = strip(lines[lnum] or '')
  if current:match('^%s*[%}%)%]]') then
    result = result - step
  end
  if result < 0 then
    return 0
  end
  return result
end

function M.expr()
  local lnum = vim.v.lnum
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  return M.compute(lines, lnum, vim.fn.shiftwidth())
end

return M
