local fn = vim.fn
local utils = {}

-- Remove bundled default mappings; pcall guards in case they were already
-- deleted by an earlier source or a different Neovim version.
for _, km in ipairs({
  { { "n" }, "gcc" },
  { { "n", "x", "o" }, "gc" },
  { { "n" }, "grr" },
  { { "n" }, "grt" },
  { { "n" }, "grn" },
  { { "n" }, "gri" },
  { { "n", "x" }, "gra" },
}) do
  pcall(vim.keymap.del, km[1], km[2])
end

-- Silence deprecation notices when g:disable_deprecate is truthy or > 0;
-- the (x or 0) guard prevents comparing nil/boolean with a number;
-- note a set 0 is still truthy in Lua and silences as well
if vim.g.disable_deprecate or (vim.g.disable_deprecate or 0) > 0 then
  vim.deprecate = function() end
end

function _G.inspect(item)
  vim.print(item)
end

function _G.executable(...)
  return fn.executable(...) > 0
end

-- File path functions
function utils.abs_path()
  return fn['utils#abs_path']()
end

function utils.abs_dir()
  return fn['utils#abs_dir']()
end

function utils.file_name()
  return fn['utils#file_name']()
end

function utils.get_root_dir(...)
  return fn['utils#get_root_dir'](...)
end

-- String utility functions
function utils.trim(str)
  return fn['utils#trim'](str)
end

function utils.expand_path(path, ...)
  return fn['utils#expand'](path, ...)
end

-- System detection functions (using utils#)
function utils.is_win()
  return fn['utils#is_win']() > 0
end

function utils.is_linux()
  return fn['utils#is_linux']() > 0
end

function utils.is_unix()
  return fn['utils#is_unix']() > 0
end

function utils.is_macos()
  return fn['utils#is_macos']() > 0
end

function utils.has_gui()
  return fn['utils#has_gui']() > 0
end

function utils.has_tmux()
  return fn['utils#is_unix']() > 0 and vim.fn.exists('$TMUX') > 0
end

-- Package management functions (using utils#)
function utils.get(name)
  return fn['pack#get'](name) > 0
end

function utils.installed(name)
  return fn['pack#installed'](name) > 0
end

function utils.planned(name)
  return fn['pack#planned'](name) > 0
end

function utils.installed_lsp()
  return fn['pack#installed_lsp']() > 0
end

function utils.installed_cmp()
  return fn['pack#installed_cmp']() > 0
end

function utils.installed_blink()
  return fn['pack#installed_blink']() > 0
end

function utils.installed_coc()
  return fn['pack#installed_coc']() > 0
end


return utils
