-- Indentation for Tandem.
--
-- Tandem's layout is bracket-driven: a block, a literal, an argument list and a
-- parameter list all open with a bracket and close with one, every statement
-- ends with `;`, and the canonical indent is two spaces per level. The indent
-- of a line is the depth of the open brackets before it, with one level taken
-- off when the line itself starts by closing a bracket.
--
-- A block `{` opens one level from the line it starts on, not from the parens
-- that line also opened: `const timer = (async (): void => {` puts its body at
-- one level in, and `})();` closes back to the line's own level, which is what
-- `tandem fmt` writes. A paren or array bracket still adds a continuation level
-- for the lines it spans.
--
-- Strings, template literals, regular expressions, line comments and block
-- comments are skipped while counting brackets, so a bracket inside one of
-- them never moves the depth. A line that starts inside a template literal
-- keeps its indent (`-1`), because that text is part of the string.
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
    level = 0,
    frames = {},
    paren_depth = 0,
    in_block_comment = false,
    in_template = false,
    regex_allowed = true,
    pending_switch = false,
    switch_paren_depth = 0,
    prev_token = nil,
    case_line = false,
  }
end

local OBJECT_KEYWORDS = {
  ['return'] = true,
  ['throw'] = true,
  ['case'] = true,
  ['yield'] = true,
  ['import'] = true,
  ['export'] = true,
  ['let'] = true,
  ['const'] = true,
  ['typeof'] = true,
  ['await'] = true,
  ['in'] = true,
  ['of'] = true,
  ['instanceof'] = true,
  ['delete'] = true,
}

local function brace_is_block(prev, is_case)
  if not prev then
    return true
  end
  if prev.type == 'punc' then
    if is_case and prev.text == ':' then
      return true
    end
    return prev.text == ')' or prev.text == '}' or prev.text == ';' or prev.text == '{'
  end
  if prev.type == 'op' then
    return prev.text == '=>'
  end
  if prev.type == 'kw' then
    return not OBJECT_KEYWORDS[prev.text]
  end
  return true
end

local function top_switch(state)
  for i = #state.frames, 1, -1 do
    if state.frames[i].is_switch then
      return state.frames[i]
    end
  end
  return nil
end

local function total_case_extra(state)
  local total = 0
  for _, frame in ipairs(state.frames) do
    if frame.is_switch then
      total = total + frame.case_extra
    end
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
    local sw = top_switch(state)
    if sw and state.level == sw.body_level then
      if trimmed:match('^case[%s:({]') or trimmed:match('^default%s*:') then
        info.is_case = true
      end
    end
  end
  state.case_line = info.is_case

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
      local kind = 'paren'
      if state.pending_switch and state.paren_depth == state.switch_paren_depth then
        kind = 'switch'
        state.pending_switch = false
      elseif brace_is_block(prev, info.is_case) then
        kind = 'block'
      end
      info.events[#info.events + 1] = { op = 'open', kind = kind }
      if kind ~= 'paren' then
        info.opens_block = true
      end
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
  local line_level = state.level - (info.starts_with_close and 1 or 0)
  if line_level < 0 then
    line_level = 0
  end
  local blocks_opened = 0
  for _, event in ipairs(info.events) do
    if event.op == 'open' then
      if event.kind == 'paren' then
        state.frames[#state.frames + 1] = { kind = 'paren', base = state.level }
        state.level = state.level + 1
      else
        local base = line_level + blocks_opened
        local frame = {
          kind = 'block',
          base = base,
          is_switch = event.kind == 'switch',
          body_level = base + 1,
          case_extra = 0,
        }
        state.frames[#state.frames + 1] = frame
        state.level = base + 1
        blocks_opened = blocks_opened + 1
      end
    else
      local frame = table.remove(state.frames)
      if frame then
        state.level = frame.base
      end
    end
  end
  if info.is_case then
    local sw = top_switch(state)
    if sw then
      sw.case_extra = info.opens_block and 0 or 1
    end
  end
end

local function indent_for(info, state, step)
  if info.starts_in_template then
    return -1
  end
  local level = state.level
  local extra = total_case_extra(state)
  if info.is_case then
    local sw = top_switch(state)
    if sw then
      extra = extra - sw.case_extra
    end
    return math.max(0, (level + extra) * step)
  end
  if info.starts_with_close then
    local top = state.frames[#state.frames]
    if top and top.is_switch then
      extra = extra - top.case_extra
    end
    return math.max(0, (level - 1 + extra) * step)
  end
  return math.max(0, (level + extra) * step)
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
