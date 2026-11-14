local M = {}

-- Delegate to the user's own root detection (autoload/utils.vim, g:root_patterns / VCS markers).
-- utils#get_root_dir returns a raw forward-slash path, safe for Lua finders.
function M.root(kind)
  local root
  if kind == 'git' then
    root = vim.fn['utils#get_root_dir']('.git')
  elseif kind == 'vcs' then
    root = vim.fn['utils#get_vcs_dir']()
  else
    root = vim.fn['utils#get_root_dir']()
  end
  return root ~= '' and root or vim.fn.getcwd()
end


local snacks = require('snacks')

local function jump(picker, item, action)
  picker:norm(function()
    -- :sbuffer must not reuse the picker's real-buffer preview window.
    local switchbuf = vim.o.switchbuf
    vim.o.switchbuf = ''
    local ok, err = pcall(require('snacks.picker.actions').jump, picker, item, action)
    vim.o.switchbuf = switchbuf
    if not ok then
      error(err)
    end
  end)
end

-- fzf / LeaderF style preview scrolling: C-f / C-b move the preview one line
-- down / up. snacks' built-in preview_scroll_* actions move half a page.
---@param picker snacks.Picker
---@param up boolean
local function preview_scroll(picker, up)
  local win = picker.preview and picker.preview.win
  if not (win and win:valid()) then
    return
  end
  vim.api.nvim_win_call(win.win, function()
    vim.cmd('normal! ' .. (up and '\25' or '\5')) -- <C-y> up, <C-e> down
  end)
end

snacks.setup({
  bigfile = { enabled = true },
  words = { enabled = true },
  input = { enabled = true },
  explorer = { enabled = true },
  indent = { enabled = false },
  notifier = { enabled = true, timeout = 3000 },
  image = {
    enabled = true,
    doc = {
      enabled = true,
      inline = true,
      float = true,
      max_width = 80,
      max_height = 40,
    },
    math = { enabled = false },
  },
  picker = {
    enabled = true,
    ui_select = true,
    -- Fuzzy filtering ignores case everywhere. rg's --smart-case is hardcoded
    -- by the grep source, and its args are appended afterwards, so -i wins.
    matcher = { smartcase = false },
    sources = {
      grep = { args = { "-i" } },
      grep_buffers = { args = { "-i" } },
      grep_word = { args = { "-i" } },
      git_grep = { ignorecase = true },
      explorer = {
        jump = { close = true },
        layout = { preset = "default", preview = false },
      },
    },
    actions = {
      confirm = jump,
      jump = jump,
      edit = jump,
      -- one line at a time (C-f / C-b defaults above), fzf / LeaderF style;
      -- snacks' own versions move half a page
      preview_scroll_down = function(picker)
        preview_scroll(picker, false)
      end,
      preview_scroll_up = function(picker)
        preview_scroll(picker, true)
      end,
    },
    win = {
      input = {
        keys = {
          ['<C-x>'] = { 'edit_split', mode = { 'i', 'n' } },
          ['<Esc>'] = { 'close', mode = { 'n', 'i' } },
          ['<C-]>'] = { 'edit_vsplit', mode = { 'i', 'n' } },
        },
      },
      list = {
        keys = {
          ['<C-]>'] = 'edit_vsplit',
          ['<C-x>'] = 'edit_split',
        },
      },
    },
  },
})

snacks.toggle.indent():map("<leader>I")

vim.keymap.set('n', '<M-k>n', function()
  snacks.picker.notifications()
end, { silent = true, desc = 'Search notification history' })

vim.keymap.set('n', 'ZF', function()
  snacks.zen()
end, { silent = true, desc = 'Toggle Zen' })

vim.keymap.set('n', 'ZO', function()
  snacks.zen.zoom()
end, { silent = true, desc = 'Toggle Zoom' })

-- Available even when FZF or LeaderF owns the common finder mappings.
vim.api.nvim_create_user_command('SnacksPicker', function()
  snacks.picker()
end, { desc = 'Choose a Snacks picker' })

vim.keymap.set('n', '<leader>fo', function()
  snacks.explorer()
end, { silent = true, nowait = true, desc = 'Open file explorer' })

vim.keymap.set('n', '<leader>fe', function()
  snacks.scratch()
end, { silent = true, nowait = true, desc = 'Toggle scratch buffer' })

vim.keymap.set('n', '<leader>fs', function()
  snacks.scratch.select()
end, { silent = true, nowait = true, desc = 'Select scratch buffer' })

return M
