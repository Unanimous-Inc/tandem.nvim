-- Text objects over the tree-sitter tree, driven by queries/tandem/textobjects.scm.
--
-- The plugin has no dependencies, so this is the whole of it: a query lookup,
-- a search for the innermost node of a capture that contains the cursor, and a
-- selection. The range functions are public so the tests (and a user mapping
-- of their own) can ask where a text object is without moving the cursor.

local M = {}

local QUERY_NAME = 'textobjects'

local function buffer_of(buf)
  return (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
end

function M.query()
  local ok, found = pcall(vim.treesitter.query.get, 'tandem', QUERY_NAME)
  if not ok or not found then
    return nil
  end
  return found
end

local function root_of(buf)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, 'tandem')
  if not ok or not parser then
    return nil
  end
  local trees = parser:parse()
  if not trees or not trees[1] then
    return nil
  end
  return trees[1]:root()
end

local function contains(sr, sc, er, ec, row, col)
  if row < sr or row > er then
    return false
  end
  if row == sr and col < sc then
    return false
  end
  if row == er and col >= ec then
    return false
  end
  return true
end

local function size(sr, sc, er, ec)
  return (er - sr) * 1e6 + (ec - sc)
end

-- Adjacent line comments are one comment text object, the way `//` blocks
-- read: the comment above a function, not one line of it. The tree treats
-- each comment as its own node, so this walks the buffer text either side.
local function comment_block(sr, sc, er, ec, buf)
  local last_row = ec > 0 and er or er - 1

  local function line_at(row)
    if row < 0 or row >= vim.api.nvim_buf_line_count(buf) then
      return nil
    end
    return vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
  end

  while true do
    local following = line_at(last_row + 1)
    if not following or not following:match('^%s*//') then
      break
    end
    last_row = last_row + 1
    er, ec = last_row, #following
  end
  while true do
    local previous = line_at(sr - 1)
    if not previous or not previous:match('^%s*//') then
      break
    end
    local indent = previous:match('^(%s*)')
    sr, sc = sr - 1, #indent
  end
  return sr, sc, er, ec
end

-- The inside of a braced body: one character in from each delimiter, then past
-- the whitespace around it, so a delete leaves the braces and the layout
-- intact. Rows are absolute and columns are byte columns, end exclusive.
local function inside_body(sr, sc, er, ec, buf)
  local lines = vim.api.nvim_buf_get_lines(buf, sr, er + 1, false)
  if #lines == 0 then
    return nil
  end

  local offsets, total = {}, 0
  for index, line in ipairs(lines) do
    offsets[index] = total
    total = total + #line + 1
  end
  local text = table.concat(lines, '\n')

  local function flat(row, col)
    return offsets[row - sr + 1] + col
  end

  local first = flat(sr, sc) + 1
  local last = flat(er, ec) - 2
  while first < last and text:sub(first + 1, first + 1):match('%s') do
    first = first + 1
  end
  while last > first and text:sub(last + 1, last + 1):match('%s') do
    last = last - 1
  end
  if first > last then
    return nil
  end

  local function position(offset)
    for index = #lines, 1, -1 do
      if offset >= offsets[index] then
        return sr + index - 1, offset - offsets[index]
      end
    end
    return sr, 0
  end

  local start_row, start_col = position(first)
  local end_row, end_col = position(last)
  return start_row, start_col, end_row, end_col + 1
end

-- Where the text object named by `capture` is, as 0-based row and byte columns
-- with an exclusive end: { start_row, start_col, end_row, end_col }. The
-- position defaults to the cursor.
function M.range(capture, pos, buf)
  buf = buffer_of(buf)
  local row, col
  if pos then
    row, col = pos[1], pos[2]
  else
    row, col = unpack(vim.api.nvim_win_get_cursor(0))
    row = row - 1
  end

  local query = M.query()
  local root = root_of(buf)
  if not query or not root then
    return nil
  end

  local best, best_size, best_node
  for id, node in query:iter_captures(root, buf) do
    if query.captures[id] == capture then
      local sr, sc, er, ec = node:range()
      if contains(sr, sc, er, ec, row, col) then
        local this = size(sr, sc, er, ec)
        if not best or this < best_size then
          best, best_size, best_node = { sr, sc, er, ec }, this, node
        end
      end
    end
  end
  if not best then
    return nil
  end

  if capture == 'comment.around' and best_node:type() == 'line_comment' then
    return { comment_block(best[1], best[2], best[3], best[4], buf) }
  end
  if capture:match('%.inside$') then
    local sr, sc, er, ec = inside_body(best[1], best[2], best[3], best[4], buf)
    if sr then
      return { sr, sc, er, ec }
    end
  end
  return best
end

-- Select the text object: in visual mode it replaces the selection, and with
-- an operator pending the selection is what the operator takes.
function M.select(capture, buf)
  buf = buffer_of(buf)
  local range = M.range(capture, nil, buf)
  if not range then
    return false
  end
  local sr, sc, er, ec = unpack(range)
  local last_row, last_col = er, ec - 1
  if last_col < 0 then
    last_row, last_col = er - 1, 0
  end
  if not vim.fn.mode():match('[vV\22]') then
    vim.cmd('normal! v')
  end
  vim.api.nvim_win_set_cursor(0, { sr + 1, sc })
  vim.cmd('normal! o')
  vim.api.nvim_win_set_cursor(0, { last_row + 1, last_col })
  return true
end

M.captures = {
  { 'af', 'function.around', 'function' },
  { 'if', 'function.inside', 'the inside of a function' },
  { 'ac', 'class.around', 'class, interface or enum' },
  { 'ic', 'class.inside', 'the inside of a class, interface or enum' },
  { 'a/', 'comment.around', 'comment' },
}

function M.map(buf)
  for _, entry in ipairs(M.captures) do
    local keys, capture, what = entry[1], entry[2], entry[3]
    vim.keymap.set({ 'x', 'o' }, keys, function()
      M.select(capture)
    end, { buffer = buf, desc = 'Tandem ' .. what })
  end
end

function M.unmap(buf)
  for _, entry in ipairs(M.captures) do
    pcall(vim.keymap.del, { 'x', 'o' }, entry[1], { buffer = buf })
  end
end

return M
