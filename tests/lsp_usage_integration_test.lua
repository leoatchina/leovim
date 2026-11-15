-- Integration checks for M.UsageNav in conf.d/main/lua/lsp.lua.
--
-- Run through tests/lsp_usage_test.py alongside tests/lsp_usage_test.lua.
-- lsp.lua registers autocmds and requires plugin modules at load time, so the
-- plugin modules are stubbed and the LSP API surface used by UsageNav is
-- replaced with controllable fakes. No language server is started.

local root = vim.env.LEOVIM_ROOT or vim.fn.getcwd()
package.path = root .. '/conf.d/main/lua/?.lua;' .. root .. '/conf.d/init/lua/?.lua;' .. package.path

local total, failures = 0, {}

local function check(name, actual, expected)
  total = total + 1
  if vim.deep_equal(actual, expected) then
    print('ok - ' .. name)
    return
  end
  failures[#failures + 1] = string.format(
    '%s: expected %s, got %s', name, vim.inspect(expected), vim.inspect(actual))
  print('not ok - ' .. name)
end

-- Plugin modules required by lsp.lua at load time; none are needed here.
local function stub(name, value)
  package.loaded[name] = value
end
stub('utils', {
  installed_cmp = function() return false end,
  installed = function() return false end,
})
stub('cmp_nvim_lsp', { default_capabilities = function() return {} end })
stub('mason-lspconfig', { setup = function() end })
stub('conform', { setup = function() end })
stub('nvim-autopairs', { setup = function() end })
stub('call_graph', { setup = function() end })
stub('lspimport', { import = function() end })

local lsp = require('lsp')

------------------------------------------------------------------
-- LSP API fakes
------------------------------------------------------------------
local original = {
  get_clients = vim.lsp.get_clients,
  get_client_by_id = vim.lsp.get_client_by_id,
  buf_request_sync = vim.lsp.buf_request_sync,
}

local scenario

local function install_fakes()
  vim.lsp.get_clients = function(filter)
    filter = filter or {}
    local matched = {}
    for _, client in ipairs(scenario.clients or {}) do
      if (filter.method == nil or client.methods[filter.method])
          and (filter.bufnr == nil or client.bufnr == filter.bufnr) then
        matched[#matched + 1] = client
      end
    end
    return matched
  end

  vim.lsp.get_client_by_id = function(id)
    for _, client in ipairs(scenario.clients or {}) do
      if client.id == id then
        return client
      end
    end
    return nil
  end

  vim.lsp.buf_request_sync = function(_, method, params, _)
    local replies = {}
    for _, client in ipairs(scenario.clients or {}) do
      local handler = client.replies and client.replies[method]
      if handler and client.methods[method] then
        local response = handler(params, client)
        if response ~= nil then
          replies[client.id] = response
        end
      end
    end
    return replies
  end
end

local function restore_fakes()
  for name, fn in pairs(original) do
    vim.lsp[name] = fn
  end
end

local function new_client(options)
  local methods = options.methods or {
    ['textDocument/documentSymbol'] = true,
    ['textDocument/documentHighlight'] = true,
  }
  local client = {
    id = options.id,
    name = options.name or ('client' .. options.id),
    bufnr = options.bufnr,
    offset_encoding = options.encoding or 'utf-16',
    methods = methods,
    replies = options.replies or {},
    recorded = {},
  }

  function client:request_sync(method, params, _timeout, _bufnr)
    self.recorded[#self.recorded + 1] = { method = method, params = params }
    local handler = self.replies[method]
    if not handler then
      return nil
    end
    return handler(params, self)
  end

  return client
end

local function with_buffer(lines, cursor, run)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(bufnr, vim.fn.tempname() .. '.lua')
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, true, lines)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_win_set_cursor(0, cursor)
  install_fakes()
  local ok, err = pcall(run, bufnr)
  restore_fakes()
  vim.api.nvim_buf_delete(bufnr, { force = true })
  if not ok then
    failures[#failures + 1] = 'scenario raised: ' .. tostring(err)
    print('not ok - scenario raised: ' .. tostring(err))
  end
end

local function document_symbol(range)
  return function()
    return { result = { { name = 'symbol', range = range } } }
  end
end

local function highlights(ranges)
  return function()
    local result = {}
    for _, entry in ipairs(ranges) do
      result[#result + 1] = { range = entry }
    end
    return { result = result }
  end
end

local function lsp_range(sl, sc, el, ec)
  return { start = { line = sl, character = sc }, ['end'] = { line = el, character = ec } }
end

------------------------------------------------------------------
-- 1. 中文行：utf-16 客户端，next 跳到“文”
------------------------------------------------------------------
with_buffer({ 'local 中文 = 1', 'x = 中文' }, { 1, 3 }, function(bufnr)
  -- 光标在字节 3；引用：'中' 6..9、'文' 9..12（utf-16 character 6..7 与 7..8）
  local client = new_client({
    id = 1,
    bufnr = bufnr,
    encoding = 'utf-16',
    replies = {
      ['textDocument/documentSymbol'] = document_symbol(lsp_range(0, 0, 1, 6)),
      ['textDocument/documentHighlight'] = highlights({
        lsp_range(0, 6, 0, 7),
        lsp_range(0, 7, 0, 8),
      }),
    },
  })
  scenario = { clients = { client } }

  check('utf-16 导航返回成功', lsp.UsageNav('next'), true)
  check('utf-16 导航落点', vim.api.nvim_win_get_cursor(0), { 1, 6 })
  check('utf-16 设置 lsp_usage_found', vim.g.lsp_usage_found, 1)
  check('utf-16 请求位置用 utf-16 字符列',
    client.recorded[1].params.position, { line = 0, character = 3 })
end)

------------------------------------------------------------------
-- 2. 混合编码：highlight 来自 utf-32 客户端
------------------------------------------------------------------
with_buffer({ 'x = 中文 + 🙂' }, { 1, 11 }, function(bufnr)
  -- 作用域来自 utf-16 客户端；引用 '🙂' 来自 utf-32 客户端：character 9..10 -> 字节 13..17
  local symbol_client = new_client({
    id = 1,
    bufnr = bufnr,
    encoding = 'utf-16',
    methods = { ['textDocument/documentSymbol'] = true },
    replies = {
      ['textDocument/documentSymbol'] = document_symbol(lsp_range(0, 0, 0, 11)),
    },
  })
  local highlight_client = new_client({
    id = 2,
    bufnr = bufnr,
    encoding = 'utf-32',
    replies = {
      ['textDocument/documentHighlight'] = highlights({ lsp_range(0, 9, 0, 10) }),
    },
  })
  scenario = { clients = { symbol_client, highlight_client } }

  check('utf-32 客户端导航返回成功', lsp.UsageNav('next'), true)
  check('utf-32 客户端落点换算为字节列', vim.api.nvim_win_get_cursor(0), { 1, 13 })
  -- 光标字节 11 是 '+'：utf-32 计数为 7；旧实现会直接发 11
  check('utf-32 客户端请求位置按自身编码换算',
    highlight_client.recorded[1].params.position, { line = 0, character = 7 })
  check('utf-16 客户端不受影响', #symbol_client.recorded, 0)
end)

------------------------------------------------------------------
-- 3. 错误响应：不跳转并交由上游回退
------------------------------------------------------------------
with_buffer({ 'local 中文 = 1' }, { 1, 0 }, function(bufnr)
  local client = new_client({
    id = 1,
    bufnr = bufnr,
    replies = {
      ['textDocument/documentSymbol'] = document_symbol(lsp_range(0, 0, 0, 12)),
      ['textDocument/documentHighlight'] = function()
        return { err = { code = -32603, message = 'boom' } }
      end,
    },
  })
  scenario = { clients = { client } }

  check('错误响应不跳转', lsp.UsageNav('next'), false)
  check('错误响应清除标记', vim.g.lsp_usage_found, 0)
  check('错误响应保持光标', vim.api.nvim_win_get_cursor(0), { 1, 0 })
end)

------------------------------------------------------------------
-- 4. 空引用：不跳转
------------------------------------------------------------------
with_buffer({ 'local 中文 = 1' }, { 1, 0 }, function(bufnr)
  local client = new_client({
    id = 1,
    bufnr = bufnr,
    replies = {
      ['textDocument/documentSymbol'] = document_symbol(lsp_range(0, 0, 0, 12)),
      ['textDocument/documentHighlight'] = function()
        return { result = {} }
      end,
    },
  })
  scenario = { clients = { client } }

  check('空引用不跳转', lsp.UsageNav('next'), false)
  check('空引用清除标记', vim.g.lsp_usage_found, 0)
end)

------------------------------------------------------------------
-- 5. 只有其他 URI 的 SymbolInformation：没有可用作用域
------------------------------------------------------------------
with_buffer({ 'local 中文 = 1' }, { 1, 0 }, function(bufnr)
  local client = new_client({
    id = 1,
    bufnr = bufnr,
    replies = {
      ['textDocument/documentSymbol'] = function()
        return { result = {
          { name = 'elsewhere', location = {
            uri = 'file:///definitely/not/this/buffer.lua',
            range = lsp_range(0, 0, 0, 12),
          } },
        } }
      end,
      ['textDocument/documentHighlight'] = highlights({ lsp_range(0, 6, 0, 7) }),
    },
  })
  scenario = { clients = { client } }

  check('其他缓冲区符号不参与作用域', lsp.UsageNav('next'), false)
  check('其他缓冲区符号不清除失败标记语义', vim.g.lsp_usage_found, 0)
end)

------------------------------------------------------------------
-- 6. 同一 URI 的 SymbolInformation：可用作作用域
------------------------------------------------------------------
with_buffer({ 'local 中文 = 1' }, { 1, 6 }, function(bufnr)
  local client = new_client({
    id = 1,
    bufnr = bufnr,
    replies = {
      ['textDocument/documentSymbol'] = function()
        return { result = {
          { name = 'here', location = {
            uri = vim.uri_from_bufnr(bufnr),
            range = lsp_range(0, 0, 0, 12),
          } },
        } }
      end,
      ['textDocument/documentHighlight'] = highlights({ lsp_range(0, 7, 0, 8) }),
    },
  })
  scenario = { clients = { client } }

  check('当前缓冲区 SymbolInformation 作为作用域', lsp.UsageNav('next'), true)
  check('当前缓冲区 SymbolInformation 落点', vim.api.nvim_win_get_cursor(0), { 1, 9 })
end)

------------------------------------------------------------------
-- 7. prev 语义：从中文第二个字回到第一个字
------------------------------------------------------------------
with_buffer({ 'local 中文 = 1' }, { 1, 12 }, function(bufnr)
  local client = new_client({
    id = 1,
    bufnr = bufnr,
    replies = {
      ['textDocument/documentSymbol'] = document_symbol(lsp_range(0, 0, 0, 12)),
      ['textDocument/documentHighlight'] = highlights({
        lsp_range(0, 6, 0, 7),
        lsp_range(0, 7, 0, 8),
      }),
    },
  })
  scenario = { clients = { client } }

  check('prev 回到前一个引用', lsp.UsageNav('prev'), true)
  check('prev 落点', vim.api.nvim_win_get_cursor(0), { 1, 6 })
end)

------------------------------------------------------------------
-- 汇总
------------------------------------------------------------------
print(string.format('\n%d checks, %d failed', total, #failures))
for _, failure in ipairs(failures) do
  print('  FAIL ' .. failure)
end
if #failures > 0 then
  os.exit(1)
end
os.exit(0)
