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
-- Strings, template literals, line comments and block comments are skipped
-- while counting brackets, so a bracket inside one of them never moves the
-- depth. A line that starts inside a template literal keeps its indent (`-1`),
-- because that text is part of the string.
--
-- A `case`/`default` label inside a switch sits at the switch body's level and
-- its statements sit one level deeper, which is the layout `tandem fmt` writes.

local M = {}

M.expr_string = "v:lua.require'tandem.indent'.expr()"

local VALUE_KEYWORDS = {
  ['true'] = true,
  ['false'] = true,
  ['null'] = true,
  ['undefined'] = true,
  ['this'] = true,
  ['super'] = true,
}

local KEYWORDS = {
  ['fn'] = true,
  ['let'] = true,
  ['const'] = true,
  ['mut'] = true,
  ['if'] = true,
  ['else'] = true,
  ['while'] = true,
  ['for'] = true,
  ['in'] = true,
  ['of'] = true,
  ['return'] = true,
  ['break'] = true,
  ['continue'] = true,
  ['switch'] = true,
  ['case'] = true,
  ['default'] = true,
  ['class'] = true,
  ['extends'] = true,
  ['implements'] = true,
  ['interface'] = true,
  ['enum'] = true,
  ['type'] = true,
  ['import'] = true,
  ['export'] = true,
  ['from'] = true,
  ['as'] = true,
  ['new'] = true,
  ['typeof'] = true,
  ['instanceof'] = true,
  ['delete'] = true,
  ['void'] = true,
  ['throw'] = true,
  ['try'] = true,
  ['catch'] = true,
  ['finally'] = true,
  ['do'] = true,
  ['defer'] = true,
  ['async'] = true,
  ['await'] = true,
  ['yield'] = true,
  ['static'] = true,
  ['get'] = true,
  ['set'] = true,
  ['public'] = true,
  ['private'] = true,
  ['protected'] = true,
  ['abstract'] = true,
  ['readonly'] = true,
  ['is'] = true,
  ['kind'] = true,
  ['borrow'] = true,
}

local function new_state()
  return {
    depth = 0,
    switch_stack = {},
    paren_depth = 0,
    in_block_comment = false,
    in_template = false,
    regex_allowed = true,
    pending_switch = false,
    switch_paren_depth = 0,
    prev_token = nil,
  }
end

local function total_case_extra(switches)
  local total = 0
  for _, entry in ipairs(switches) do
    total = total + entry.case_extra
  end
  return total
end

local function scan_line(line, state)
  local info = {
    events = {},
    starts_with_close = false,
    is_case = false,
    opens_block = false,
    starts_in_template = state.in_template,
  }
  local n = #line
  local i = 1
  local prev = state.prev_token

  if not state.in_block_comment and not state.in_template then
    local trimmed = line:gsub('^%s+', '')
    local first = trimmed:sub(1, 1)
    if first == '}' or first == ')' or first == ']' then
      info.starts_with_close = true
    end
    local top = state.switch_stack[#state.switch_stack]
    if top and state.depth == top.body_depth then
      if trimmed:match('^case[%s:({]') or trimmed:match('^default%s*:') then
        info.is_case = true
      end
    end
  end

  while i <= n do
    local c = line:sub(i, i)
    if state.in_block_comment then
      local close = line:find('*/', i, true)
      if close then
        state.in_block_comment = false
        i = close + 2
      else
        i = n + 1
      end
    elseif state.in_template then
      if c == '\\' then
        i = i + 2
      elseif c == '`' then
        state.in_template = false
        state.regex_allowed = false
        prev = { type = 'value', text = '`' }
        i = i + 1
      else
        i = i + 1
      end
    elseif c:match('%s') then
      i = i + 1
    elseif c == '/' and line:sub(i + 1, i + 1) == '/' then
      break
    elseif c == '/' and line:sub(i + 1, i + 1) == '*' then
      state.in_block_comment = true
      i = i + 2
    elseif c == '"' or c == "'" then
      local quote = c
      i = i + 1
      while i <= n do
        local ch = line:sub(i, i)
        if ch == '\\' then
          i = i + 2
        elseif ch == quote then
          i = i + 1
          break
        else
          i = i + 1
        end
      end
      state.regex_allowed = false
      prev = { type = 'str', text = quote }
    elseif c == '`' then
      state.in_template = true
      state.regex_allowed = false
      prev = { type = 'value', text = '`' }
      i = i + 1
    elseif c == '/' and state.regex_allowed then
      i = i + 1
      local in_class = false
      while i <= n do
        local ch = line:sub(i, i)
        if ch == '\\' then
          i = i + 2
        elseif ch == '[' then
          in_class = true
          i = i + 1
        elseif ch == ']' then
          in_class = false
          i = i + 1
        elseif ch == '/' and not in_class then
          i = i + 1
          break
        else
          i = i + 1
        end
      end
      while i <= n and line:sub(i, i):match('[%a]') do
        i = i + 1
      end
      state.regex_allowed = false
      prev = { type = 'regex', text = '/' }
    elseif c:match('[%a_$]') then
      local j = i
      while j <= n and line:sub(j, j):match('[%w_$]') do
        j = j + 1
      end
      local word = line:sub(i, j - 1)
      if word == 'switch' and not (prev and prev.type == 'punc' and prev.text == '.') then
        state.pending_switch = true
        state.switch_paren_depth = state.paren_depth
      end
      if VALUE_KEYWORDS[word] then
        state.regex_allowed = false
        prev = { type = 'value', text = word }
      elseif KEYWORDS[word] then
        state.regex_allowed = true
        prev = { type = 'kw', text = word }
      else
        state.regex_allowed = false
        prev = { type = 'name', text = word }
      end
      i = j
    elseif c:match('%d') then
      local j = i
      while j <= n and line:sub(j, j):match('[%w_%.]') do
        j = j + 1
      end
      state.regex_allowed = false
      prev = { type = 'num', text = '0' }
      i = j
    elseif c == '{' then
      local kind = 'block'
      if state.pending_switch and state.paren_depth == state.switch_paren_depth then
        kind = 'switch'
        state.pending_switch = false
      end
      info.events[#info.events + 1] = { op = 'open', kind = kind }
      info.opens_block = true
      state.regex_allowed = true
      prev = { type = 'punc', text = '{' }
      i = i + 1
    elseif c == '}' then
      info.events[#info.events + 1] = { op = 'close', kind = 'block' }
      if state.paren_depth == state.switch_paren_depth then
        state.pending_switch = false
      end
      state.regex_allowed = false
      prev = { type = 'punc', text = '}' }
      i = i + 1
    elseif c == '(' then
      state.paren_depth = state.paren_depth + 1
      info.events[#info.events + 1] = { op = 'open', kind = 'paren' }
      state.regex_allowed = true
      prev = { type = 'punc', text = '(' }
      i = i + 1
    elseif c == ')' then
      state.paren_depth = state.paren_depth - 1
      info.events[#info.events + 1] = { op = 'close', kind = 'paren' }
      state.regex_allowed = false
      prev = { type = 'punc', text = ')' }
      i = i + 1
    elseif c == '[' then
      info.events[#info.events + 1] = { op = 'open', kind = 'paren' }
      state.regex_allowed = true
      prev = { type = 'punc', text = '[' }
      i = i + 1
    elseif c == ']' then
      info.events[#info.events + 1] = { op = 'close', kind = 'paren' }
      state.regex_allowed = false
      prev = { type = 'punc', text = ']' }
      i = i + 1
    elseif c == ';' then
      state.pending_switch = false
      state.regex_allowed = true
      prev = { type = 'punc', text = ';' }
      i = i + 1
    elseif c == '=' and line:sub(i + 1, i + 1) == '>' then
      state.regex_allowed = true
      prev = { type = 'op', text = '=>' }
      i = i + 2
    elseif (c == '+' or c == '-') and line:sub(i + 1, i + 1) == c then
      state.regex_allowed = false
      prev = { type = 'op', text = c .. c }
      i = i + 2
    elseif c:match('[%p]') then
      state.regex_allowed = true
      prev = { type = 'punc', text = c }
      i = i + 1
    else
      state.regex_allowed = true
      prev = { type = 'op', text = c }
      i = i + 1
    end
  end

  state.prev_token = prev
  return info
end

local function apply(info, state)
  local delta = 0
  for _, event in ipairs(info.events) do
    if event.op == 'open' then
      delta = delta + 1
      if event.kind == 'switch' then
        state.switch_stack[#state.switch_stack + 1] = {
          body_depth = state.depth + delta,
          case_extra = 0,
        }
      end
    else
      delta = delta - 1
    end
  end
  state.depth = state.depth + delta
  while #state.switch_stack > 0 and state.depth < state.switch_stack[#state.switch_stack].body_depth do
    table.remove(state.switch_stack)
  end
  if info.is_case then
    local top = state.switch_stack[#state.switch_stack]
    if top then
      top.case_extra = info.opens_block and 0 or 1
    end
  end
end

local function indent_for(info, state, step)
  if info.starts_in_template then
    return -1
  end
  local depth = state.depth
  local extra = total_case_extra(state.switch_stack)
  local top = state.switch_stack[#state.switch_stack]
  if info.is_case then
    if top then
      extra = extra - top.case_extra
    end
    return math.max(0, (depth + extra) * step)
  end
  if info.starts_with_close then
    if top and depth == top.body_depth then
      extra = extra - top.case_extra
    end
    return math.max(0, (depth - 1 + extra) * step)
  end
  return math.max(0, (depth + extra) * step)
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
  local state = new_state()
  for i = 1, lnum do
    local info = scan_line(lines[i] or '', state)
    if i == lnum then
      return indent_for(info, state, step)
    end
    apply(info, state)
  end
  return 0
end

function M.expr()
  local lnum = vim.v.lnum
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  return M.compute(lines, lnum, vim.fn.shiftwidth())
end

return M
