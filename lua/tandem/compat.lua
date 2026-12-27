-- Compatibility shims for the Neovim 0.9 APIs.
--
-- The plugin supports Neovim 0.9, where :checkhealth uses report_* instead of
-- ok/error/info, vim.lsp has get_active_clients instead of get_clients, and
-- vim.fs has no root(). Each helper uses the newer API when it exists and the
-- 0.9 shape otherwise.

local M = {}

local function health_call(new_name, old_name, message)
  local health = vim.health
  if health[new_name] then
    return health[new_name](message)
  end
  return health[old_name](message)
end

function M.health_start(title)
  return health_call('start', 'report_start', title)
end

function M.health_ok(message)
  return health_call('ok', 'report_ok', message)
end

function M.health_info(message)
  return health_call('info', 'report_info', message)
end

function M.health_error(message)
  return health_call('error', 'report_error', message)
end

function M.lsp_clients(filter)
  if vim.lsp.get_clients then
    return vim.lsp.get_clients(filter)
  end
  return vim.lsp.get_active_clients(filter)
end

function M.fs_root(buf, markers)
  if vim.fs.root then
    return vim.fs.root(buf, markers)
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == '' then
    return nil
  end
  local uv = vim.uv or vim.loop
  local dir = vim.fs.dirname(name)
  while dir and dir ~= '' do
    for _, marker in ipairs(markers) do
      if uv.fs_stat(dir .. '/' .. marker) then
        return dir
      end
    end
    local parent = vim.fs.dirname(dir)
    if parent == dir then
      break
    end
    dir = parent
  end
  return nil
end

return M
