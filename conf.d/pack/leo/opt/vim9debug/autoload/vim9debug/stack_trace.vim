vim9script
# vim9debug: StackTrace view.
#
# The third of the five main windows: the call stack / threads list. The
# original has no WinBar for this window (only buffer mappings), so neither has
# this port.

var s_buf = 0
var s_win = 0

legacy def vim9debug#stack_trace#Start(sid: number, win: number): bool
  s_win = win
  s_buf = vim9debug#ui#ScratchBuffer(vim9debug#ui#BufferName('StackTrace'))
  if s_buf <= 0
    return false
  endif
  vim9debug#ui#ShowBuffer(win, s_buf)
  vim9debug#ui#SetWinFix(win, 'winfixheight')

  var mappings = vim9debug#settings#Mappings('stack_trace')
  for key in get(mappings, 'expand_or_jump', ['<CR>'])
    execute 'nnoremap <silent> <buffer=' .. s_buf .. '> ' .. key
      .. ' <Cmd>call vim9debug#stack_trace#Jump()<CR>'
  endfor
  return true
enddef

legacy def vim9debug#stack_trace#Stop(): void
  s_buf = 0
  s_win = 0
enddef

legacy def vim9debug#stack_trace#Buffer(): number
  return s_buf
enddef

legacy def vim9debug#stack_trace#Window(): number
  return s_win
enddef

legacy def vim9debug#stack_trace#Render(lines: list<string>): bool
  if s_buf <= 0 || !bufexists(s_buf)
    return false
  endif
  setbufvar(s_buf, '&modifiable', true)
  deletebufline(s_buf, 1, '$')
  setbufline(s_buf, 1, lines)
  setbufvar(s_buf, '&modifiable', false)
  return true
enddef

legacy def vim9debug#stack_trace#Append(lines: list<string>): bool
  if s_buf <= 0 || !bufexists(s_buf)
    return false
  endif
  setbufvar(s_buf, '&modifiable', true)
  appendbufline(s_buf, '$', lines)
  setbufvar(s_buf, '&modifiable', false)
  return true
enddef

legacy def vim9debug#stack_trace#Contents(): list<string>
  if s_buf <= 0 || !bufexists(s_buf)
    return []
  endif
  return getbufline(s_buf, 1, '$')
enddef

# Jump to the frame under the cursor (needs the frame list from the DAP layer).
legacy def vim9debug#stack_trace#Jump(): bool
  if exists('*vim9debug#dap#JumpToFrame')
    return call('vim9debug#dap#JumpToFrame', [line('.')])
  endif
  vim9debug#ui#Message('no stack frames yet (DAP layer not loaded)')
  return false
enddef

# -------------------------------------------------------- threads / frames
#
# The session fills in the thread list and the stack frames of the stopped
# thread; this module only formats them. The current frame is marked with ">"
# and carries the line number that :Vim9Debug* frame jumps use.

var s_threads: list<dict<any>> = []
var s_frames: list<dict<any>> = []
var s_current = -1
var s_thread = 0
var s_nodes: list<dict<any>> = []

legacy def vim9debug#stack_trace#SetThreads(threads: list<dict<any>>, current: number = 0): void
  s_threads = deepcopy(threads)
  s_thread = current
enddef

legacy def vim9debug#stack_trace#Threads(): list<dict<any>>
  return deepcopy(s_threads)
enddef

legacy def vim9debug#stack_trace#SetFrames(frames: list<dict<any>>, current: number = -1): void
  s_frames = deepcopy(frames)
  s_current = current
enddef

legacy def vim9debug#stack_trace#Frames(): list<dict<any>>
  return deepcopy(s_frames)
enddef

legacy def vim9debug#stack_trace#Frame(index: number): dict<any>
  if index < 0 || index >= len(s_frames)
    return {}
  endif
  return deepcopy(s_frames[index])
enddef

legacy def vim9debug#stack_trace#Current(): number
  return s_current
enddef

legacy def vim9debug#stack_trace#SetCurrent(index: number): void
  s_current = index
  vim9debug#stack_trace#RenderFrames()
enddef

legacy def vim9debug#stack_trace#FormatFrame(frame: dict<any>, index: number, current: bool): string
  var marker = current ? '> ' : '  '
  var name = vim9debug#dap#Str(get(frame, 'name', '<anonymous>'))
  var file = ''
  var source: any = get(frame, 'source', {})
  if type(source) == v:t_dict
    file = vim9debug#dap#Str(get(source, 'path', get(source, 'name', '')))
  endif
  var line = str2nr(vim9debug#dap#Str(get(frame, 'line', 0)))
  var text = marker .. '#' .. index .. ' ' .. name
  if file != ''
    text ..= '  ' .. fnamemodify(file, ':t') .. ':' .. line
  endif
  return text
enddef

legacy def vim9debug#stack_trace#RenderFrames(): bool
  var lines: list<string> = []
  var nodes: list<dict<any>> = []

  if len(s_threads) > 1
    lines->add('Threads:')
    nodes->add({kind: 'info', index: -1, lnum: 0})
    for thread in s_threads
      var thread_id = str2nr(vim9debug#dap#Str(get(thread, 'id', 0)))
      var mark = thread_id == s_thread ? '*' : ' '
      lines->add('  ' .. mark .. ' #' .. thread_id .. ' ' .. vim9debug#dap#Str(get(thread, 'name', '')))
      nodes->add({kind: 'info', index: -1, lnum: 0})
    endfor
  endif

  var index = 0
  for frame in s_frames
    lines->add(vim9debug#stack_trace#FormatFrame(frame, index, index == s_current))
    nodes->add({
      kind: 'frame',
      index: index,
      id: str2nr(vim9debug#dap#Str(get(frame, 'id', 0))),
      lnum: 0,
    })
    index += 1
  endfor

  if empty(lines)
    lines->add('No stack frames (not stopped)')
    nodes->add({kind: 'info', index: -1, lnum: 0})
  endif

  var lnum = 1
  for node in nodes
    node.lnum = lnum
    lnum += 1
  endfor
  s_nodes = nodes
  return vim9debug#stack_trace#Render(lines)
enddef

legacy def vim9debug#stack_trace#RenderThreads(): bool
  return vim9debug#stack_trace#RenderFrames()
enddef

legacy def vim9debug#stack_trace#Nodes(): list<dict<any>>
  return deepcopy(s_nodes)
enddef

# Index of the frame rendered on `lnum`, -1 when the line is not a frame.
legacy def vim9debug#stack_trace#FrameIndexAt(lnum: number): number
  if lnum <= 0 || lnum > len(s_nodes)
    return -1
  endif
  var node = s_nodes[lnum - 1]
  if get(node, 'kind', '') !=# 'frame'
    return -1
  endif
  return str2nr(vim9debug#dap#Str(get(node, 'index', -1)))
enddef

legacy def vim9debug#stack_trace#FrameAt(lnum: number): dict<any>
  var index = vim9debug#stack_trace#FrameIndexAt(lnum)
  if index < 0
    return {}
  endif
  return vim9debug#stack_trace#Frame(index)
enddef

legacy def vim9debug#stack_trace#FrameIdAt(lnum: number): number
  var frame = vim9debug#stack_trace#FrameAt(lnum)
  return str2nr(vim9debug#dap#Str(get(frame, 'id', 0)))
enddef
