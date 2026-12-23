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

local function strip(text)
  local out = text:gsub('//.*$', '')
  out = out:gsub('"(\\\\.|[^"\\\\])*"', '""')
  out = out:gsub("'(\\\\.|[^'\\\\])*'", "''")
  out = out:gsub('`[^`]*`', '``')
  return out
end

local function delta(text)
  local opens = select(2, text:gsub('[%{%(%[]', ''))
  local closes = select(2, text:gsub('[%}%)%]]', ''))
  return opens - closes
end

function M.expr()
  local lnum = vim.v.lnum
  local previous = vim.fn.prevnonblank(lnum - 1)
  if previous <= 0 then
    return 0
  end

  local indent = vim.fn.indent(previous)
  local step = vim.fn.shiftwidth()
  local result = indent + delta(strip(vim.fn.getline(previous))) * step

  -- A line that starts by closing a bracket belongs to the level outside it.
  local current = strip(vim.fn.getline(lnum))
  if current:match('^%s*[%}%)%]]') then
    result = result - step
  end

  if result < 0 then
    return 0
  end
  return result
end

return M
