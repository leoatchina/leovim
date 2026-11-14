local jupynium = require('jupynium')

jupynium.setup({
  default_notebook_URL = vim.g.jupynium_url,
  use_default_keybindings = false,
})

-- Upstream keymaps are disabled above, so provide the buffer-local set here.
-- `M<Cr>` / `M<Space>` are literal `M` + key, not Alt combos.
local function start_sync()
  local url = vim.t.jupynium_url or ''
  vim.cmd('JupyniumStartSync' .. (url == '' and '' or ' ' .. url))
end

local function set_maps(buf)
  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, silent = true, desc = desc })
  end

  map('n', 'M<Cr>', start_sync, 'Jupynium start sync on the selected URL')
  map('n', 'MR', '<Cmd>JupyniumRun<Cr>', 'Jupynium run')
  map('n', 'MK', '<Cmd>JupyniumKernelHover<Cr>', 'Jupynium kernel hover')
  map('n', 'MS', '<Cmd>JupyniumKernelSelect<Cr>', 'Jupynium kernel select')
  map('n', 'MT', '<Cmd>JupyniumRunInTerminal<Cr>', 'Jupynium run in terminal')
  map('n', 'MQ', '<Cmd>JupyniumStopSync<Cr>', 'Jupynium stop sync')
  map('n', 'MB', '<Cmd>JupyniumScrollToCell<Cr>', 'Jupynium scroll to cell')
  map('n', 'MU', '<Cmd>JupyniumScrollUp<Cr>', 'Jupynium scroll up')
  map('n', 'MD', '<Cmd>JupyniumScrollDown<Cr>', 'Jupynium scroll down')
  map({ 'n', 'x' }, 'ML', '<Cmd>JupyniumExecuteSelectedCells<Cr>', 'Jupynium execute selected cells')
  map({ 'n', 'x' }, 'MC', '<Cmd>JupyniumClearSelectedCellsOutputs<Cr>', 'Jupynium clear selected cells outputs')
  map('n', 'MM', '<Cmd>JupyniumExecuteSelectedCellsForward<Cr>', 'Jupynium execute selected cells and go to next cell')
  map('n', '<M-M>', '<Cmd>JupyniumCommands<Cr>', 'Jupynium commands')
end

-- Distinct augroup: jupynium.setup() owns the `jupynium` group with clear = true.
vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('cfg_jupynium', { clear = true }),
  pattern = { 'python', 'r' },
  callback = function(event)
    set_maps(event.buf)
  end,
})
