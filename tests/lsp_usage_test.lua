-- Isolated checks for conf.d/main/lua/lsp_usage.lua.
--
-- Run through tests/lsp_usage_test.py (headless nvim, no user config):
--   nvim --headless -u NONE -l tests/lsp_usage_test.lua
--
-- The module is pure logic, so almost everything below feeds it a fake
-- buffer context; only the ctx factory and cursor clamping touch a real
-- (scratch) buffer.

local root = vim.env.LEOVIM_ROOT or vim.fn.getcwd()
package.path = root .. '/conf.d/main/lua/?.lua;' .. package.path

local usage = require('lsp_usage')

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

local function ctx_of(lines)
  local by_index = {}
  for index, line in ipairs(lines) do
    by_index[index - 1] = line
  end
  return {
    line_count = function() return #lines end,
    get_line = function(line) return by_index[line] end,
  }
end

local function range(sl, sc, el, ec)
  return { start = { line = sl, col = sc }, ['end'] = { line = el, col = ec } }
end

------------------------------------------------------------------
-- 编码互转
------------------------------------------------------------------
-- "local 中文 = 1": '中' 起于字节 6,'文' 起于字节 9,' ' 在 12
local bmp = 'local 中文 = 1'
-- 'local s = "🙂中"': 🙂 占字节 11..14, 中 起于 15, 结尾引号 18
local emoji = 'local s = "🙂中"'

check('char_to_byte utf-16 BMP 首字', usage.char_to_byte(bmp, 'utf-16', 6), 6)
check('char_to_byte utf-16 BMP 次字', usage.char_to_byte(bmp, 'utf-16', 7), 9)
check('char_to_byte utf-16 BMP 空格', usage.char_to_byte(bmp, 'utf-16', 8), 12)
check('char_to_byte utf-32 BMP 次字', usage.char_to_byte(bmp, 'utf-32', 7), 9)
check('char_to_byte utf-16 emoji 后中文', usage.char_to_byte(emoji, 'utf-16', 13), 15)
check('char_to_byte utf-16 行尾', usage.char_to_byte(emoji, 'utf-16', 15), 19)
check('char_to_byte utf-32 emoji 后中文', usage.char_to_byte(emoji, 'utf-32', 12), 15)
check('char_to_byte utf-32 结尾引号', usage.char_to_byte(emoji, 'utf-32', 13), 18)
check('char_to_byte utf-8 等于字节列', usage.char_to_byte(emoji, 'utf-8', 15), 15)
check('char_to_byte 越界收敛', usage.char_to_byte(bmp, 'utf-16', 99), 16)
check('char_to_byte 负数拒绝', usage.char_to_byte(bmp, 'utf-16', -1), nil)
check('char_to_byte 非字符串拒绝', usage.char_to_byte(nil, 'utf-16', 0), nil)

check('byte_to_char utf-16 中文', usage.byte_to_char(emoji, 'utf-16', 15), 13)
check('byte_to_char utf-16 行尾', usage.byte_to_char(emoji, 'utf-16', 19), 15)
check('byte_to_char utf-32 中文', usage.byte_to_char(emoji, 'utf-32', 15), 12)
check('byte_to_char 多字节中间向下取整', usage.byte_to_char(emoji, 'utf-16', 12), 11)
check('byte_to_char 越界收敛', usage.byte_to_char(bmp, 'utf-16', 99), 12)
check('byte_to_char 负数拒绝', usage.byte_to_char(bmp, 'utf-16', -1), nil)

-- ASCII 场景必须与旧行为一致：任何编码下 character 都等于字节列
local ascii = 'local value = 1'
local ascii_consistent = true
for _, encoding in ipairs({ 'utf-8', 'utf-16', 'utf-32' }) do
  for _, column in ipairs({ 0, 5, 6, 12, #ascii }) do
    if usage.char_to_byte(ascii, encoding, column) ~= column
        or usage.byte_to_char(ascii, encoding, column) ~= column then
      ascii_consistent = false
    end
  end
end
check('ASCII 各编码与旧行为一致', ascii_consistent, true)

------------------------------------------------------------------
-- position / range -> 字节坐标
------------------------------------------------------------------
local ctx = ctx_of({ bmp, emoji })

check('position_to_bytes utf-16',
  usage.position_to_bytes({ line = 1, character = 13 }, 'utf-16', ctx),
  { line = 1, col = 15 })
check('position_to_bytes 越界行拒绝',
  usage.position_to_bytes({ line = 9, character = 0 }, 'utf-16', ctx), nil)
check('position_to_bytes 非表拒绝', usage.position_to_bytes(nil, 'utf-16', ctx), nil)

check('range_to_bytes 多行保留结束列',
  usage.range_to_bytes({
    start = { line = 0, character = 7 },
    ['end'] = { line = 1, character = 13 },
  }, 'utf-16', ctx),
  { start = { line = 0, col = 9 }, ['end'] = { line = 1, col = 15 } })
check('range_to_bytes end 超出缓冲区收敛到末尾',
  usage.range_to_bytes({
    start = { line = 0, character = 0 },
    ['end'] = { line = 9, character = 0 },
  }, 'utf-16', ctx),
  { start = { line = 0, col = 0 }, ['end'] = { line = 1, col = 19 } })
check('range_to_bytes 逆序拒绝',
  usage.range_to_bytes({
    start = { line = 1, character = 13 },
    ['end'] = { line = 0, character = 0 },
  }, 'utf-16', ctx), nil)

------------------------------------------------------------------
-- 响应解析
------------------------------------------------------------------
local symbol_result = {
  {
    name = 'Outer',
    range = { start = { line = 0, character = 0 }, ['end'] = { line = 1, character = 15 } },
    children = {
      { name = 'Inner', range = { start = { line = 0, character = 6 }, ['end'] = { line = 0, character = 8 } } },
    },
  },
}
check('symbol_ranges DocumentSymbol 含子符号',
  usage.symbol_ranges(symbol_result, 'utf-16', ctx),
  {
    { start = { line = 0, col = 0 }, ['end'] = { line = 1, col = 19 } },
    { start = { line = 0, col = 6 }, ['end'] = { line = 0, col = 12 } },
  })

local info_same = {
  { name = 'Here', location = {
    uri = 'file:///current.lua',
    range = { start = { line = 0, character = 7 }, ['end'] = { line = 0, character = 8 } },
  } },
}
local info_other = {
  { name = 'There', location = {
    uri = 'file:///elsewhere.lua',
    range = { start = { line = 0, character = 7 }, ['end'] = { line = 0, character = 8 } },
  } },
}
local accept_current = function(uri) return uri == 'file:///current.lua' end
check('symbol_ranges SymbolInformation 接受当前缓冲区',
  usage.symbol_ranges(info_same, 'utf-16', ctx, accept_current),
  { { start = { line = 0, col = 9 }, ['end'] = { line = 0, col = 12 } } })
check('symbol_ranges SymbolInformation 过滤其他缓冲区',
  usage.symbol_ranges(info_other, 'utf-16', ctx, accept_current), {})
check('symbol_ranges 空/错误响应', usage.symbol_ranges(nil, 'utf-16', ctx), {})
check('symbol_ranges 无接受器时保留 SymbolInformation',
  #usage.symbol_ranges(info_other, 'utf-16', ctx), 1)

check('highlight_ranges 跳过无 range 项并换算',
  usage.highlight_ranges({
    { range = { start = { line = 1, character = 13 }, ['end'] = { line = 1, character = 15 } } },
    { kind = 1 },
    'junk',
  }, 'utf-16', ctx),
  { { start = { line = 1, col = 15 }, ['end'] = { line = 1, col = 19 } } })
check('highlight_ranges 空响应', usage.highlight_ranges(nil, 'utf-16', ctx), {})

check('uri_is_buffer 非法 uri 不抛错',
  usage.uri_is_buffer('::not a uri::', vim.api.nvim_get_current_buf()), false)

------------------------------------------------------------------
-- 作用域与引用选择
------------------------------------------------------------------
local outer = range(0, 0, 1, 19)
local inner = range(0, 6, 0, 12)


check('pick_scope 取最内层',
  usage.pick_scope({ outer, inner }, { line = 0, col = 7 }), inner)
check('pick_scope 光标在作用域之外',
  usage.pick_scope({ inner }, { line = 1, col = 0 }), nil)
check('pick_scope end 排他',
  usage.pick_scope({ outer, inner }, { line = 0, col = 12 }), outer)
check('pick_scope 跨度相同取起点更靠后',
  usage.pick_scope({ range(0, 0, 1, 0), range(0, 2, 1, 0) }, { line = 0, col = 5 }),
  range(0, 2, 1, 0))
check('pick_scope 空列表', usage.pick_scope({}, { line = 0, col = 0 }), nil)

check('within_scope 完全在内', usage.within_scope(range(0, 6, 0, 9), inner), true)
check('within_scope 起点越界', usage.within_scope(range(0, 0, 0, 9), inner), false)
check('within_scope 终点越界', usage.within_scope(range(0, 6, 1, 0), inner), false)
check('within_scope 相等范围', usage.within_scope(inner, inner), true)

check('normalize 排序、去重并丢弃非法项',
  usage.normalize({
    range(1, 0, 1, 4),
    range(0, 6, 0, 9),
    range(0, 6, 0, 9),
    range(0, 9, 0, 6),
    { start = { line = 0, col = 0 } },
  }),
  { range(0, 6, 0, 9), range(1, 0, 1, 4) })

local list = { range(0, 0, 0, 3), range(0, 10, 0, 13), range(1, 0, 1, 3) }
check('pick_destination first', usage.pick_destination(list, { line = 0, col = 11 }, 'first'), list[1])
check('pick_destination next', usage.pick_destination(list, { line = 0, col = 11 }, 'next'), list[3])
check('pick_destination next 到尾部循环',
  usage.pick_destination(list, { line = 2, col = 0 }, 'next'), list[1])
check('pick_destination prev', usage.pick_destination(list, { line = 0, col = 11 }, 'prev'), list[1])
check('pick_destination prev 到头部循环',
  usage.pick_destination(list, { line = 0, col = 1 }, 'prev'), list[3])
check('pick_destination 空列表', usage.pick_destination({}, { line = 0, col = 0 }, 'next'), nil)

check('cursor_position 1-based 行号',
  usage.cursor_position(range(1, 15, 1, 19), ctx), { line = 2, col = 15 })
check('cursor_position 越界列收敛',
  usage.cursor_position(range(0, 99, 0, 99), ctx), { line = 1, col = 16 })
check('cursor_position 多字节中间回退到字符边界',
  usage.cursor_position(range(1, 12, 1, 19), ctx), { line = 2, col = 11 })
check('cursor_position 空范围', usage.cursor_position(nil, ctx), nil)

------------------------------------------------------------------
-- 混合编码：utf-16 的作用域 + utf-32/utf-16 的引用
------------------------------------------------------------------
do
  local mixed = ctx_of({ 'x = 中文 + 🙂' })
  -- utf-16: 作用域覆盖整行，character 0..11
  local scope_frames = usage.symbol_ranges({
    { name = 'line', range = { start = { line = 0, character = 0 }, ['end'] = { line = 0, character = 11 } } },
  }, 'utf-16', mixed)
  local scope = usage.pick_scope(scope_frames, { line = 0, col = 8 })
  check('混合编码 作用域覆盖整行', scope, range(0, 0, 0, 17))

  -- utf-32 客户端报告的 '文'：character 5..6 -> 字节 7..10
  -- utf-16 客户端报告的 '🙂'：character 9..11 -> 字节 13..17
  local occurrences = {}
  vim.list_extend(occurrences, usage.highlight_ranges({
    { range = { start = { line = 0, character = 5 }, ['end'] = { line = 0, character = 6 } } },
  }, 'utf-32', mixed))
  vim.list_extend(occurrences, usage.highlight_ranges({
    { range = { start = { line = 0, character = 9 }, ['end'] = { line = 0, character = 11 } } },
  }, 'utf-16', mixed))
  check('混合编码 引用换算到同一字节坐标系', occurrences, {
    { start = { line = 0, col = 7 }, ['end'] = { line = 0, col = 10 } },
    { start = { line = 0, col = 13 }, ['end'] = { line = 0, col = 17 } },
  })

  local in_scope = {}
  for _, item in ipairs(usage.normalize(occurrences)) do
    if usage.within_scope(item, scope) then
      in_scope[#in_scope + 1] = item
    end
  end
  check('混合编码 normalize 后仍是两条', #in_scope, 2)
  check('混合编码 next 跳到 emoji 引用',
    usage.pick_destination(in_scope, { line = 0, col = 11 }, 'next'),
    { start = { line = 0, col = 13 }, ['end'] = { line = 0, col = 17 } })
  check('混合编码 prev 回到中文引用',
    usage.pick_destination(in_scope, { line = 0, col = 11 }, 'prev'),
    { start = { line = 0, col = 7 }, ['end'] = { line = 0, col = 10 } })
end

------------------------------------------------------------------
-- 真实缓冲区上下文
------------------------------------------------------------------
do
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, true, { bmp, emoji })
  local real = usage.buffer_context(bufnr)
  check('buffer_context 行数', real.line_count(), 2)
  check('buffer_context 读取多字节行', real.get_line(1), emoji)
  check('buffer_context 越界行返回 nil', real.get_line(2), nil)
  check('buffer_context 负数行返回 nil', real.get_line(-1), nil)
  check('buffer_context 缓存后仍一致', real.get_line(0), bmp)
  check('buffer_context 落点光标',
    usage.cursor_position(range(1, 18, 1, 19), real), { line = 2, col = 18 })
  vim.api.nvim_buf_delete(bufnr, { force = true })
end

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
