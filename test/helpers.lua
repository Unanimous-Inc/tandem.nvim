-- Shared helpers for the spec files: temporary directories, files, buffers,
-- fake executables and waiting for asynchronous work.

local M = {}

function M.tempdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  return dir
end

function M.write(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
  local content = type(lines) == 'table' and table.concat(lines, '\n') or lines
  local file = assert(io.open(path, 'wb'))
  file:write(content)
  file:close()
  return path
end

function M.read(path)
  local file = assert(io.open(path, 'rb'))
  local content = file:read('*a')
  file:close()
  return content
end

function M.executable(path, body)
  M.write(path, body)
  vim.fn.setfperm(path, 'rwxr-xr-x')
  return path
end

function M.with_tempdir(fn)
  local dir = M.tempdir()
  local ok, result = xpcall(function()
    return fn(dir)
  end, debug.traceback)
  M.cleanup_buffers()
  vim.fn.delete(dir, 'rf')
  if not ok then
    error(result, 0)
  end
  return result
end

function M.open(path)
  vim.cmd('edit! ' .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_buf()
end

function M.wait_for(predicate, timeout)
  return vim.wait(timeout or 5000, predicate, 25)
end

function M.lines(buf)
  return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
end

function M.set_lines(buf, lines)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
end

function M.cleanup_buffers()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  end
end

return M
