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
--
-- A `case`/`default` label inside a switch sits at the switch body's level and
-- its statements sit one level deeper, which is the layout `tandem fmt` writes.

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

local function total_case_extra(switches)
  local total = 0
  for _, entry in ipairs(switches) do
    total = total + entry.case_extra
  end
  return total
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
  local switches = {}
  for i = 1, lnum do
    local stripped = strip(lines[i] or '')
    local line_delta = delta(stripped)
    local trimmed = stripped:gsub('^%s+', '')
    local top = switches[#switches]
    local is_case = top ~= nil
      and depth == top.body_depth
      and (trimmed:match('^case[%s:({]') ~= nil or trimmed:match('^default%s*:') ~= nil)
    if i == lnum then
      local extra = total_case_extra(switches)
      if is_case and top then
        extra = extra - top.case_extra
        return math.max(0, (depth + extra) * step)
      end
      if trimmed:match('^[%}%)%]]') then
        if top and depth == top.body_depth then
          extra = extra - top.case_extra
        end
        return math.max(0, (depth - 1 + extra) * step)
      end
      return math.max(0, (depth + extra) * step)
    end
    depth = depth + line_delta
    while #switches > 0 and depth < switches[#switches].body_depth do
      table.remove(switches)
    end
    if stripped:match('switch%s*%b()%s*{') then
      switches[#switches + 1] = { body_depth = depth, case_extra = 0 }
    end
    if is_case then
      top = switches[#switches]
      if top then
        top.case_extra = line_delta > 0 and 0 or 1
      end
    end
  end
  return 0
end

function M.expr()
  local lnum = vim.v.lnum
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  return M.compute(lines, lnum, vim.fn.shiftwidth())
end

return M
