-- 局部引用导航（sj/sk/sh）的坐标换算与选择逻辑。
--
-- LSP 的 position.character 以客户端自己的 offset_encoding（utf-8/utf-16/utf-32）
-- 计数，而 Neovim 光标列是当前缓冲区的 UTF-8 字节列。二者混用会在中文、emoji
-- 等非 ASCII 行上偏移，多个编码不同的客户端之间也无法直接比较。
--
-- 本模块的约定：
--   * 出参/入参凡是 "LSP position" 都带 character，按调用方给出的 encoding 解释；
--   * 模块内部比较、排序、去重全部在 “当前缓冲区的字节坐标” 上完成，
--     字节坐标统一表示为 { line = 0-based, col = 字节列 }；
--   * 本文件被 require 时不做任何副作用，方便被 tests/lsp_usage_test.lua 单独加载。

local M = {}

--------------------------------------------------
-- 基础工具
--------------------------------------------------
local function clamp(value, low, high)
  if value < low then
    return low
  end
  if value > high then
    return high
  end
  return value
end

-- 同一坐标系下的位置比较：a 在前返回 -1，相同 0，在后 1
function M.compare(a, b)
  if a.line ~= b.line then
    return a.line < b.line and -1 or 1
  end
  if a.col ~= b.col then
    return a.col < b.col and -1 or 1
  end
  return 0
end

-- 位置是否落在缓冲区内（line 为 0-based）
local function valid_line(ctx, line)
  if type(line) ~= 'number' or line ~= math.floor(line) or line < 0 then
    return nil
  end
  if line >= ctx.line_count() then
    return nil
  end
  return line
end

--------------------------------------------------
-- 编码互转
--------------------------------------------------
-- LSP character（encoding 计数）-> 缓冲区字节列
-- strict_indexing = false：越界按边界收敛，避免服务器给出超长 offset 时抛错
function M.char_to_byte(line, encoding, character)
  if type(line) ~= 'string' or type(character) ~= 'number' or character < 0 then
    return nil
  end
  local ok, byte_col = pcall(vim.str_byteindex, line, encoding or 'utf-16', character, false)
  if not ok or type(byte_col) ~= 'number' then
    return nil
  end
  return clamp(byte_col, 0, #line)
end

-- 缓冲区字节列 -> LSP character（encoding 计数）
-- 落在多字节字符中间时向下取整到字符起点：vim.str_utfindex 自身按字符末尾取整，
-- 直接用会把光标推到下一个字符，这里先用 charidx/byteidx 收敛到起点。
function M.byte_to_char(line, encoding, byte_col)
  if type(line) ~= 'string' or type(byte_col) ~= 'number' or byte_col < 0 then
    return nil
  end
  local col = clamp(byte_col, 0, #line)
  if col < #line then
    local ok_char, char_index = pcall(vim.fn.charidx, line, col)
    if ok_char and type(char_index) == 'number' then
      local ok_byte, char_byte = pcall(vim.fn.byteidx, line, char_index)
      if ok_byte and type(char_byte) == 'number' then
        col = char_byte
      end
    end
  end
  local ok, character = pcall(vim.str_utfindex, line, encoding or 'utf-16', col, false)
  if not ok or type(character) ~= 'number' then
    return nil
  end
  return character
end

--------------------------------------------------
-- 缓冲区上下文：本次导航内缓存行文本
--------------------------------------------------
-- 返回 { get_line = function(line0) -> string|nil, line_count = function() -> integer }
function M.buffer_context(bufnr)
  local lines, count = {}, nil
  local function total()
    if count == nil then
      count = vim.api.nvim_buf_line_count(bufnr)
    end
    return count
  end
  return {
    line_count = total,
    get_line = function(line)
      if type(line) ~= 'number' or line < 0 or line >= total() then
        return nil
      end
      if lines[line] == nil then
        lines[line] = vim.api.nvim_buf_get_lines(bufnr, line, line + 1, true)[1] or ''
      end
      return lines[line]
    end,
  }
end

-- 缓冲区末尾位置（0-based line，字节列）
local function eof_position(ctx)
  local last = ctx.line_count() - 1
  if last < 0 then
    return nil
  end
  return { line = last, col = #(ctx.get_line(last) or '') }
end

--------------------------------------------------
-- LSP position / range -> 字节坐标
--------------------------------------------------
function M.position_to_bytes(position, encoding, ctx)
  if type(position) ~= 'table' then
    return nil
  end
  local line = valid_line(ctx, position.line)
  if not line then
    return nil
  end
  local text = ctx.get_line(line)
  if not text then
    return nil
  end
  local col = M.char_to_byte(text, encoding, position.character or 0)
  if not col then
    return nil
  end
  return { line = line, col = col }
end

-- range 转字节坐标；end 落在缓冲区之后时收敛到末尾（而不是丢弃整个范围）
function M.range_to_bytes(range, encoding, ctx)
  if type(range) ~= 'table' then
    return nil
  end
  local start_pos = M.position_to_bytes(range.start, encoding, ctx)
  if not start_pos then
    return nil
  end
  local end_pos = M.position_to_bytes(range['end'], encoding, ctx)
  if not end_pos then
    local end_line = type(range['end']) == 'table' and range['end'].line or nil
    if type(end_line) == 'number' and end_line >= ctx.line_count() then
      end_pos = eof_position(ctx)
    end
  end
  if not end_pos then
    return nil
  end
  if M.compare(start_pos, end_pos) > 0 then
    return nil
  end
  return { start = start_pos, ['end'] = end_pos }
end

--------------------------------------------------
-- 响应解析
--------------------------------------------------
-- documentSymbol 响应 -> 字节范围列表
-- DocumentSymbol 用自身 range；SymbolInformation 用 location.range，且只接受
-- accept_uri 判定属于当前缓冲区的结果。
function M.symbol_ranges(result, encoding, ctx, accept_uri)
  local ranges = {}
  if type(result) ~= 'table' then
    return ranges
  end

  local function walk(symbols)
    for _, symbol in ipairs(symbols) do
      if type(symbol) ~= 'table' then
        goto continue
      end
      if type(symbol.range) == 'table' then
        local converted = M.range_to_bytes(symbol.range, encoding, ctx)
        if converted then
          ranges[#ranges + 1] = converted
        end
        if type(symbol.children) == 'table' then
          walk(symbol.children)
        end
      elseif type(symbol.location) == 'table' and type(symbol.location.range) == 'table' then
        local accept = true
        if accept_uri and symbol.location.uri ~= nil then
          accept = accept_uri(symbol.location.uri)
        end
        if accept then
          local converted = M.range_to_bytes(symbol.location.range, encoding, ctx)
          if converted then
            ranges[#ranges + 1] = converted
          end
        end
      end
      ::continue::
    end
  end

  walk(result)
  return ranges
end

-- documentHighlight 响应 -> 字节范围列表
function M.highlight_ranges(result, encoding, ctx)
  local ranges = {}
  if type(result) ~= 'table' then
    return ranges
  end
  for _, highlight in ipairs(result) do
    if type(highlight) == 'table' and type(highlight.range) == 'table' then
      local converted = M.range_to_bytes(highlight.range, encoding, ctx)
      if converted then
        ranges[#ranges + 1] = converted
      end
    end
  end
  return ranges
end

-- uri 是否指向该缓冲区；非法 uri 一律视为不匹配，不抛错
function M.uri_is_buffer(uri, bufnr)
  if type(uri) ~= 'string' or uri == '' then
    return false
  end
  local ok, resolved = pcall(vim.uri_to_bufnr, uri)
  if not ok then
    return false
  end
  return resolved == bufnr
end

--------------------------------------------------
-- 作用域与引用选择
--------------------------------------------------
-- 最内层作用域：包含光标（end 排他）且行跨度最小；跨度相同取起点更靠后的
function M.pick_scope(ranges, cursor)
  local best, best_span = nil, nil
  for _, range in ipairs(ranges or {}) do
    if type(range) == 'table' and range.start and range['end'] then
      local contains = M.compare(range.start, cursor) <= 0 and M.compare(cursor, range['end']) < 0
      if contains then
        local span = range['end'].line - range.start.line
        if
          best == nil
          or span < best_span
          or (span == best_span and M.compare(range.start, best.start) > 0)
        then
          best, best_span = range, span
        end
      end
    end
  end
  return best
end

-- 引用范围是否整体落在作用域内（作用域 end 排他，引用按包含处理）
function M.within_scope(range, scope)
  if type(range) ~= 'table' or type(scope) ~= 'table' then
    return false
  end
  return M.compare(scope.start, range.start) <= 0 and M.compare(range['end'], scope['end']) <= 0
end

-- 排序 + 去重（同一 start/end 只保留一份）；非法范围在此丢弃
function M.normalize(ranges)
  local list = {}
  for _, range in ipairs(ranges or {}) do
    if type(range) == 'table' and range.start and range['end']
        and M.compare(range.start, range['end']) <= 0 then
      list[#list + 1] = range
    end
  end
  table.sort(list, function(a, b)
    local by_start = M.compare(a.start, b.start)
    if by_start ~= 0 then
      return by_start < 0
    end
    return M.compare(a['end'], b['end']) < 0
  end)
  local unique = {}
  for _, range in ipairs(list) do
    local previous = unique[#unique]
    if not previous
        or M.compare(previous.start, range.start) ~= 0
        or M.compare(previous['end'], range['end']) ~= 0 then
      unique[#unique + 1] = range
    end
  end
  return unique
end

-- 按方向选择落点，保持原有循环语义：
--   first 取第一个；prev 取光标前最后一个（到头部则回到最后一个）；
--   next（及其他取值）取光标后第一个（到尾部则回到第一个）
function M.pick_destination(list, cursor, direction)
  if type(list) ~= 'table' or #list == 0 then
    return nil
  end
  if direction == 'first' then
    return list[1]
  end
  if direction == 'prev' then
    for index = #list, 1, -1 do
      if M.compare(list[index]['end'], cursor) < 0 then
        return list[index]
      end
    end
    return list[#list]
  end
  for _, range in ipairs(list) do
    if M.compare(range.start, cursor) > 0 then
      return range
    end
  end
  return list[1]
end

-- 落点光标：1-based 行号 + 合法字节列（越界收敛，并回退到字符边界）
function M.cursor_position(range, ctx)
  if type(range) ~= 'table' then
    return nil
  end
  local text = ctx.get_line(range.start.line)
  if not text then
    return nil
  end
  local col = clamp(range.start.col, 0, #text)
  local character = M.byte_to_char(text, 'utf-8', col)
  if character then
    local snapped = M.char_to_byte(text, 'utf-8', character)
    if snapped then
      col = snapped
    end
  end
  return { line = range.start.line + 1, col = col }
end

return M
