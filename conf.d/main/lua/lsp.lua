local M = {}
local n = { "n" }
local x = { "x" }
local nx = { "n", "x" }
local map = vim.keymap.set
local utils = require('utils')
local autocmd = vim.api.nvim_create_autocmd
local lsp_capabilities = vim.lsp.protocol.make_client_capabilities()
lsp_capabilities.textDocument.foldingRange = {
    dynamicRegistration = true,
    lineFoldingOnly = true
}
lsp_capabilities.textDocument.semanticTokens.multilineTokenSupport = true
lsp_capabilities.textDocument.completion.completionItem.snippetSupport = true
--------------------------------------------
-- diagnostic
--------------------------------------------
vim.diagnostic.enable(false)
local config = {
  update_in_insert = false,
  virtual_text = false,
  underline = true,
  severity_sort = true,
  signs = {
    text = {
      [vim.diagnostic.severity.ERROR] = "",
      [vim.diagnostic.severity.WARN] = "",
      [vim.diagnostic.severity.HINT] = "",
      [vim.diagnostic.severity.INFO] = "",
    },
  },
  float = {
    focusable = false,
    style = "minimal",
    border = "single",
    source = "always",
    header = "",
    prefix = "",
    suffix = "",
  },
}
vim.diagnostic.config(config)
function _G.toggle_diagnostics()
  if vim.g.diagnostics_enable then
    print("diagnostics off")
    vim.g.diagnostics_enable = false
    vim.diagnostic.enable(false)
  else
    print("diagnostics on")
    vim.g.diagnostics_enable = true
    vim.diagnostic.enable()
  end
end
-- toggle diagnostic virtual text && underline
function _G.toggle_virtual_text()
  if vim.g.diagnostic_virtual_text then
    print("virtual_text off")
    vim.g.diagnostic_virtual_text = false
  else
    print("virtual_text on")
    vim.g.diagnostic_virtual_text = true
  end
  vim.diagnostic.config({
    virtual_text = vim.g.diagnostic_virtual_text
  })
end
if utils.installed_cmp() then
  lsp_capabilities = vim.tbl_deep_extend('force', lsp_capabilities, require('cmp_nvim_lsp').default_capabilities())
end
vim.lsp.config("*", {
  capabilities = lsp_capabilities,
})
-----------------------
-- symbol icons
-----------------------
local icons = {
  Class = " ",
  Color = " ",
  Constant = " ",
  Constructor = " ",
  Enum = " ",
  EnumMember = " ",
  Event = " ",
  Field = " ",
  File = " ",
  Folder = " ",
  Function = "󰊕 ",
  Interface = " ",
  Keyword = " ",
  Method = "ƒ ",
  Module = "󰏗 ",
  Property = " ",
  Snippet = " ",
  Struct = " ",
  Text = " ",
  Unit = " ",
  Value = " ",
  Variable = " ",
}
local completion_kinds = vim.lsp.protocol.CompletionItemKind
for i, kind in ipairs(completion_kinds) do
  completion_kinds[i] = icons[kind] and icons[kind] .. kind or kind
end
-----------------------
-- CodeLens (end of line)
-----------------------
local codelens = {}
local api = vim.api
local namespace = api.nvim_create_namespace('LeoCodeLens')
local group = api.nvim_create_augroup('LeoCodeLens', { clear = true })
local buffers = {}
local codelens_enabled = true

local function render(bufnr, entries)
  local rows = {}
  for _, entry in ipairs(entries) do
    local command = entry.lens.command
    if command then
      local row = entry.lens.range.start.line
      rows[row] = rows[row] or { { '  ', 'LspCodeLens' } }
      local chunks = rows[row]
      if #chunks > 1 then
        chunks[#chunks + 1] = { ' | ', 'LspCodeLensSeparator' }
      end
      chunks[#chunks + 1] = { command.title:gsub('[\r\n]+', ' '), 'LspCodeLens' }
    end
  end
  api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
  for row, chunks in pairs(rows) do
    api.nvim_buf_set_extmark(bufnr, namespace, row, 0, {
      virt_text = chunks,
      virt_text_pos = 'eol',
      hl_mode = 'combine',
    })
  end
end

function codelens.refresh(bufnr)
  local state = buffers[bufnr]
  if not state or not state.enabled or not api.nvim_buf_is_loaded(bufnr) then
    return
  end
  state.generation = state.generation + 1
  if #vim.lsp.get_clients({ bufnr = bufnr, method = 'textDocument/codeLens' }) == 0 then
    api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
    return
  end
  local generation = state.generation
  local changedtick = api.nvim_buf_get_changedtick(bufnr)
  local function current()
    return buffers[bufnr] == state and state.enabled and state.generation == generation
      and api.nvim_buf_is_loaded(bufnr) and api.nvim_buf_get_changedtick(bufnr) == changedtick
  end
  local params = { textDocument = vim.lsp.util.make_text_document_params(bufnr) }
  vim.lsp.buf_request_all(bufnr, 'textDocument/codeLens', params, function(results)
    if not current() then
      return
    end
    local entries = {}
    for client_id, response in pairs(results) do
      if response.err then
        vim.lsp.log.error('CodeLens', response.err)
      end
      for _, lens in ipairs(response.result or {}) do
        entries[#entries + 1] = { client_id = client_id, lens = lens }
      end
    end
    table.sort(entries, function(a, b)
      if a.client_id ~= b.client_id then
        return a.client_id < b.client_id
      end
      return a.lens.range.start.character < b.lens.range.start.character
    end)
    render(bufnr, entries)
    for _, entry in ipairs(entries) do
      local client = vim.lsp.get_client_by_id(entry.client_id)
      if client and not entry.lens.command then
        client:request('codeLens/resolve', entry.lens, function(err, resolved)
          if current() and not err and resolved then
            entry.lens = resolved
            render(bufnr, entries)
          end
        end, bufnr)
      end
    end
  end)
end

local function queue_refresh(bufnr)
  local state = buffers[bufnr]
  if not state or not state.enabled then
    return
  end
  state.generation = state.generation + 1
  local generation = state.generation
  vim.defer_fn(function()
    if buffers[bufnr] == state and state.generation == generation then
      codelens.refresh(bufnr)
    end
  end, 150)
end

function codelens.attach(bufnr)
  -- Disable only the built-in display; codelens.run() still requests/executes lenses.
  vim.lsp.codelens.enable(false, { bufnr = bufnr })
  if not buffers[bufnr] then
    buffers[bufnr] = { enabled = codelens_enabled, generation = 0 }
    api.nvim_create_autocmd({ 'BufEnter', 'TextChanged', 'TextChangedI', 'InsertLeave' }, {
      group = group,
      buffer = bufnr,
      callback = function() queue_refresh(bufnr) end,
    })
    api.nvim_create_autocmd('LspDetach', {
      group = group,
      buffer = bufnr,
      callback = function() vim.schedule(function() codelens.refresh(bufnr) end) end,
    })
    api.nvim_create_autocmd('BufWipeout', {
      group = group,
      buffer = bufnr,
      callback = function() buffers[bufnr] = nil end,
    })
  end
  codelens.refresh(bufnr)
end

function codelens.toggle(bufnr)
  local state = buffers[bufnr]
  if not state then
    return
  end
  codelens_enabled = not state.enabled
  for buffer, attached in pairs(buffers) do
    attached.enabled = codelens_enabled
    attached.generation = attached.generation + 1
    if attached.enabled then
      codelens.refresh(buffer)
    elseif api.nvim_buf_is_valid(buffer) then
      api.nvim_buf_clear_namespace(buffer, namespace, 0, -1)
    end
  end
end

-- A server can refresh lenses after changes elsewhere in the workspace.
local refresh_handler = vim.lsp.handlers['workspace/codeLens/refresh']
vim.lsp.handlers['workspace/codeLens/refresh'] = function(err, result, ctx, config)
  local response = refresh_handler(err, result, ctx, config)
  if not err then
    -- get_buffers_by_client_id() is deprecated in 0.12 (removed in 0.13).
    local client = vim.lsp.get_client_by_id(ctx.client_id)
    for bufnr in pairs(client and client.attached_buffers or {}) do
      codelens.refresh(bufnr)
    end
  end
  return response
end
-------------------------
-- mason lspconfig
-------------------------
-- 装了 rustaceanvim / nvim-java 就由它们启动对应 server（排除 mason 的自动启用，避免双客户端或绕过其配置）；
-- 未装时 Rust/Java 文件没有任何客户端，mason 的 rust-analyzer 走 after/lsp/rust_analyzer.lua 自动启用。
local lsp_exclude = {}
if utils.installed('rustaceanvim') then
  table.insert(lsp_exclude, 'rust_analyzer')
end
if utils.installed('nvim-java') then
  table.insert(lsp_exclude, 'jdtls')
end
if vim.g.ensure_installed then
  if vim.fn.index(vim.g.ensure_installed, 'pyright') >= 0 then
    table.insert(lsp_exclude, 'basedpyright')
  elseif vim.fn.index(vim.g.ensure_installed, 'basedpyright') >= 0 then
    table.insert(lsp_exclude, 'pyright')
  end
end
require("mason-lspconfig").setup({
  ensure_installed = vim.g.ensure_installed and vim.tbl_filter(function(server)
    return server ~= "debugpy"
  end, vim.g.ensure_installed) or {},
  automatic_enable = {
    exclude = lsp_exclude,
  }
})
---------------------
-- LspAction
---------------------
-- main action
function M.LspAction(method, open_position)
  local handler_dict = {
    definition = 'textDocument/definition',
    declaration = 'textDocument/declaration',
    implementation = 'textDocument/implementation',
    type_definition = 'textDocument/typeDefinition',
    references = 'textDocument/references',
  }
  local handler = handler_dict[method]
  local bufnr = vim.api.nvim_get_current_buf()
  vim.api.nvim_set_var("lsp_found", 0)
  local clients = vim.lsp.get_clients({ bufnr = bufnr, method = handler })
  if #clients == 0 then
    return
  end
  local function params_fn(client)
    local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
    if method == 'references' then
      params.context = { includeDeclaration = false }
    end
    return params
  end
  -- 冷启动的服务器（如 rust-analyzer 加载工作区期间）可能立刻回空结果，重试一次
  local all_results
  for attempt = 1, 2 do
    all_results = vim.lsp.buf_request_sync(bufnr, handler, params_fn, 2000)
    local count = 0
    if type(all_results) == 'table' then
      for _, client_result in pairs(all_results) do
        local result = client_result and client_result['result']
        if type(result) == 'table' then
          if result.uri or result.targetUri then
            count = count + 1
          else
            count = count + #result
          end
        end
      end
    end
    if count > 0 or attempt == 2 then
      break
    end
    vim.wait(1500)
  end
  if type(all_results) ~= 'table' then
    return
  end
  -- collect results from all clients
  local items = {}
  for client_id, client_result in pairs(all_results) do
    local result = client_result and client_result['result']
    if type(result) == 'table' then
      -- 单个 Location（非列表）也要包成列表
      if result.uri or result.targetUri then
        result = { result }
      end
      local client = vim.lsp.get_client_by_id(client_id)
      local offset_encoding = client and client.offset_encoding or 'utf-16'
      for _, item in ipairs(vim.lsp.util.locations_to_items(result, offset_encoding)) do
        table.insert(items, item)
      end
    end
  end
  if #items == 0 then
    return
  end
  if #items > 1 or open_position == 'quickfix' then
    vim.fn.setqflist({}, ' ', { title = 'LSP ' .. method, items = items })
    vim.api.nvim_set_var("lsp_found", 1)
    return
  end
  local item = items[1]
  local same_buf = open_position == 'edit'
    and vim.uri_to_bufnr(item.user_data.uri or item.user_data.targetUri) == bufnr
  if not same_buf then
    vim.cmd(open_position .. ' ' .. vim.fn.fnameescape(item.filename))
  end
  vim.api.nvim_win_set_cursor(0, { item.lnum, math.max(item.col - 1, 0) })
  vim.api.nvim_set_var("lsp_found", 1)
end
---------------------------
-- 符号局部使用跳转 (供 tags.vim 单向调用，纯同步服务，无反向依赖)
---------------------------
local USAGE_TIMEOUT = 1000

local function usage_not_found()
  vim.api.nvim_set_var('lsp_usage_found', 0)
  return false
end

-- 坐标一律先换算成当前缓冲区的 UTF-8 字节列再比较：
-- 光标列本身就是字节列，而 LSP 的 character 是各客户端 offset_encoding 的计数。
function M.UsageNav(direction)
  local usage = require('lsp_usage')
  local bufnr = vim.api.nvim_get_current_buf()
  local ctx = usage.buffer_context(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cursor_pos = { line = cursor[1] - 1, col = cursor[2] }
  local cursor_line = ctx.get_line(cursor_pos.line)
  if not cursor_line then
    return usage_not_found()
  end
  cursor_pos.col = math.min(cursor_pos.col, #cursor_line)

  local text_document = vim.lsp.util.make_text_document_params(bufnr)

  -- 1. 最内层作用域：documentSymbol 不含位置参数，广播一次即可，
  --    各客户端的结果按自己的 offset_encoding 换算成字节坐标
  local scope_ranges = {}
  local symbol_results = vim.lsp.buf_request_sync(
    bufnr, 'textDocument/documentSymbol', { textDocument = text_document }, USAGE_TIMEOUT)
  for client_id, response in pairs(symbol_results or {}) do
    local client = vim.lsp.get_client_by_id(client_id)
    local result = response and response.result
    if client and not (response and response.err) and type(result) == 'table' then
      vim.list_extend(scope_ranges, usage.symbol_ranges(
        result,
        client.offset_encoding or 'utf-16',
        ctx,
        function(uri) return usage.uri_is_buffer(uri, bufnr) end))
    end
  end

  local scope = usage.pick_scope(scope_ranges, cursor_pos)
  if not scope then
    return usage_not_found()
  end

  -- 2. 作用域内的引用：position 必须按每个客户端自己的编码构造，
  --    所以这里逐个客户端同步请求（不做异步改造）
  local occurrences = {}
  local highlight_clients = vim.lsp.get_clients({
    bufnr = bufnr,
    method = 'textDocument/documentHighlight',
  })
  for _, client in ipairs(highlight_clients) do
    local encoding = client.offset_encoding or 'utf-16'
    local character = usage.byte_to_char(cursor_line, encoding, cursor_pos.col)
    if character then
      local ok, response = pcall(client.request_sync, client, 'textDocument/documentHighlight', {
        textDocument = text_document,
        position = { line = cursor_pos.line, character = character },
      }, USAGE_TIMEOUT, bufnr)
      local result = ok and type(response) == 'table' and not response.err and response.result
      if type(result) == 'table' then
        vim.list_extend(occurrences, usage.highlight_ranges(result, encoding, ctx))
      end
    end
  end

  local in_scope = {}
  for _, range in ipairs(usage.normalize(occurrences)) do
    if usage.within_scope(range, scope) then
      in_scope[#in_scope + 1] = range
    end
  end

  local dest = usage.pick_destination(in_scope, cursor_pos, direction)
  local target = usage.cursor_position(dest, ctx)
  if not target then
    return usage_not_found()
  end

  vim.api.nvim_win_set_cursor(0, { target.line, target.col })
  vim.api.nvim_set_var('lsp_usage_found', 1)
  return true
end
-----------------
-- lsp functions
-----------------
-- Attach
vim.api.nvim_create_autocmd('LspAttach', {
  desc = 'LSP actions',
  callback = function(args)
    local bufnr = tonumber(args.buf or args.bufnr)
    local client_id = args.data and args.data.client_id or nil
    local client = client_id and vim.lsp.get_client_by_id(client_id) or nil
    if not bufnr or not client then
      return
    end
    local opts_echo = { noremap = true, silent = false, nowait= true, buffer = bufnr }
    local opts_silent = { noremap = true, silent = true, nowait = true, buffer = bufnr }
    if client.server_capabilities.completionProvider then
      vim.api.nvim_set_option_value("omnifunc", "v:lua.vim.lsp.omnifunc", {scope = 'local', buf = bufnr})
    end
    if client.server_capabilities.definitionProvider then
      vim.api.nvim_set_option_value("tagfunc", "v:lua.vim.lsp.tagfunc", {scope = 'local', buf = bufnr})
    end
    -- signature_help
    map("i", "<C-x><C-x>", function() vim.lsp.buf.signature_help { border = 'single' } end, opts_silent)
    -- lsp info/restart
    map(nx, "<M-l>i", [[<Cmd>LspInfo<Cr>]], opts_silent)
    map(nx, "<M-l>r", [[<Cmd>LspRestart<Cr>]], opts_silent)
    -- aerial
    map(nx, "F<Cr>", [[<Cmd>AerialNavToggle<Cr>]], opts_silent)
    -- call-graph
    map(nx, "gr", [[<Cmd>CallGraphR<Cr>]], opts_silent)
    map(nx, "gh", [[<Cmd>CallGraphI<Cr>]], opts_silent)
    map(nx, "gl", vim.lsp.buf.outgoing_calls, opts_silent)
    -- diagnostic error
    map(nx, ';d', function() vim.diagnostic.jump({ count = 1, wrap = true }) end, opts_silent)
    map(nx, ',d', function() vim.diagnostic.jump({ count = -1, wrap = true }) end, opts_silent)
    map(nx, ';e', function() vim.diagnostic.jump({ count = 1, severity = vim.diagnostic.severity.ERROR, wrap = false }) end, opts_silent)
    map(nx, ',e', function() vim.diagnostic.jump({ count = -1, severity = vim.diagnostic.severity.ERROR, wrap = false }) end, opts_silent)
    -- native lsp
    map(nx, "<C-q>", function() require('conform').format({ lsp_format = 'fallback' }) end, opts_echo)
    map(nx, "K", function() vim.lsp.buf.hover { border = "rounded" } end, opts_silent)
    -- get workspace_symbol
    map(n, "<leader>S", function() Snacks.picker.lsp_workspace_symbols({ search = vim.fn.expand('<cword>') }) end, opts_silent)
    map(x, "<leader>S", ":<C-u>lua Snacks.picker.lsp_workspace_symbols({ search = vim.fn['utils#get_visual']() })<Cr>", opts_silent)
    map(nx, "cdL", [[<Cmd>lua vim.print(vim.lsp.buf.list_workspace_folders())<Cr>]], opts_silent)
    -- diagnostic
    map(nx, "<leader>o", toggle_diagnostics, opts_silent)
    map(nx, "<leader>O", toggle_virtual_text, opts_silent)
    map(nx, "<leader>d", function() Snacks.picker.diagnostics_buffer() end, opts_silent)
    map(nx, "<leader>D", function() Snacks.picker.diagnostics() end, opts_silent)
    map(nx, "<leader>e", function() Snacks.picker.diagnostics({ severity = vim.diagnostic.severity.ERROR }) end, opts_silent)
    -- inlay_hint
    if client.server_capabilities.inlayHintProvider then
      vim.lsp.inlay_hint.enable(false, { bufnr = bufnr })
    end
    map(nx, "<leader>i", function() vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled({ bufnr = bufnr }), { bufnr = bufnr }) end, opts_echo)
    -- codelens
    if #vim.lsp.get_clients({ bufnr = bufnr, method = 'textDocument/codeLens' }) > 0 then
      vim.api.nvim_set_hl(0, 'LspCodeLens', { fg = '#888888', bg = '#432345', italic = false })
      codelens.attach(bufnr)
      map(nx, "<M-c>", function() codelens.toggle(bufnr) end, opts_echo)
      map(nx, "gc", vim.lsp.codelens.run, opts_echo)
    else
      map(nx, "<M-c>", [[<Cmd>echo "No codelens for current buffer."<Cr>]], opts_echo)
      map(nx, "gc", [[<Cmd>echo "No codelens for current buffer."<Cr>]], opts_echo)
    end
    -- code action
    map(n, "<F2>", vim.lsp.buf.rename, opts_echo)
    map(n, "<M-C>", vim.lsp.buf.code_action, opts_echo)
    ---------------------------
    -- semantic token highlight: 仅在没有 Treesitter 的情况下才启用 LSP semantic tokens
    ---------------------------
    local has_ts = vim.treesitter.highlighter.active[bufnr] ~= nil
    local has_st = client.server_capabilities.semanticTokensProvider
      or (client.supports_method and client:supports_method('textDocument/semanticTokens'))
    if has_st then
      if has_ts then
        vim.lsp.semantic_tokens.enable(false, { bufnr = bufnr, client_id = client.id })
      else
        vim.lsp.semantic_tokens.enable(true, { bufnr = bufnr, client_id = client.id })
      end
    end
  end
})
-- Log
vim.api.nvim_create_user_command("LspLog", function()
  vim.cmd.vsplit(vim.lsp.log.get_filename())
end, {
  desc = "Get all the lsp logs",
})
-- Info
vim.api.nvim_create_user_command("LspInfo", function()
  vim.cmd("silent checkhealth vim.lsp")
end, {
  desc = "Get all the information about all LSP attached",
})
-- Restart
vim.api.nvim_create_user_command("LspRestart", function(opts)
  local target_name = opts.args ~= "" and opts.args or nil
  local clients = vim.lsp.get_clients(target_name and { name = target_name } or {})
  if #clients == 0 then
    if target_name then
      local ok = pcall(vim.lsp.enable, target_name)
      if ok then
        vim.notify("Starting LSP: " .. target_name, vim.log.levels.INFO)
      else
        vim.notify("No active LSP client named: " .. target_name, vim.log.levels.WARN)
      end
    else
      vim.notify("No active LSP clients to restart", vim.log.levels.WARN)
    end
    return
  end

  for _, client in ipairs(clients) do
    local client_name = client.name
    local attached_buffers = vim.tbl_keys(client.attached_buffers or {})
    vim.notify("Restarting LSP: " .. client_name, vim.log.levels.INFO)
    client:stop()
    vim.defer_fn(function()
      local ok = pcall(vim.lsp.enable, client_name)
      if not ok then
        for _, bufnr in ipairs(attached_buffers) do
          if vim.api.nvim_buf_is_valid(bufnr) then
            vim.api.nvim_exec_autocmds("FileType", { buffer = bufnr })
          end
        end
      end
      vim.notify("LSP restarted: " .. client_name, vim.log.levels.INFO)
    end, 500)
  end
end, {
  nargs = "?",
  complete = function()
    local names = {}
    for _, client in ipairs(vim.lsp.get_clients()) do
      if not vim.tbl_contains(names, client.name) then
        table.insert(names, client.name)
      end
    end
    return names
  end,
  desc = "Restart LSP client(s)",
})
------------------------------------
-- conform.nvim formatting
------------------------------------
local conform = require('conform')
conform.setup({
  -- 常用语言：按序执行，stop_after_first 用第一个可用的
  formatters_by_ft = {
    lua = { 'stylua' },
    python = { 'ruff_format', 'black', stop_after_first = true },
    javascript = { 'prettierd', 'prettier', stop_after_first = true },
    typescript = { 'prettierd', 'prettier', stop_after_first = true },
    javascriptreact = { 'prettierd', 'prettier', stop_after_first = true },
    typescriptreact = { 'prettierd', 'prettier', stop_after_first = true },
    json = { 'prettierd', 'prettier', stop_after_first = true },
    yaml = { 'prettierd', 'prettier', stop_after_first = true },
    markdown = { 'prettierd', 'prettier', stop_after_first = true },
    go = { 'gofmt' },
    rust = { 'rustfmt' },
    c = { 'clang-format' },
    cpp = { 'clang-format' },
    sh = { 'beautysh' },
  },
  -- 不自动保存格式化；<C-q> 语义由 LspAttach 映射决定
  format_on_save = false,
  default_format_opts = {
    -- 有配置的格式化器用配置的，否则回退 LSP
    lsp_format = 'fallback',
  },
})
------------------------------------
-- AutoCmd for different filetypes
------------------------------------
vim.api.nvim_create_autocmd('FileType', {
  pattern = {'python'},
  callback = function(args)
    map(nx, "<leader>A", require("lspimport").import, { buffer = args.buf, silent = true, desc = "LSP import" })
  end,
})
---------------------------
-- other related plugins
---------------------------
require("nvim-autopairs").setup({
  disable_filetype = {}
})
require('call_graph').setup({
  log_level = "info",
  reuse_buf = true,
  auto_toggle_hl = true,
  hl_delay_ms = 200,
  ref_call_max_depth = 3
})
return M
