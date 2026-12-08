vim9script
# vim9debug: Breakpoints window.
#
# The second floating area: a bottom-bar window listing all breakpoints, created
# with `botright {bottombar_height}split` inside the debug tab (same as the
# original BreakpointsView) and with the same WinBar button set:
#
#   Del | On/Off | Edit | +Line | +Func | Clr All | Clr Excp | Save | Load

var s_buf = 0
var s_win = 0
var s_items: list<dict<any>> = []
var s_next_id = 1

const BUTTONS: list<list<string>> = [
  ['Del', 'vim9debug#breakpoints#DeleteSelected()'],
  ['On/Off', 'vim9debug#breakpoints#ToggleSelected()'],
  ['Edit', 'vim9debug#breakpoints#EditSelected()'],
  ['+Line', 'vim9debug#breakpoints#AddAdvancedLine()'],
  ['+Func', 'vim9debug#breakpoints#AddAdvancedFunction()'],
  ['Clr All', 'vim9debug#breakpoints#Clear()'],
  ['Clr Excp', 'vim9debug#breakpoints#ClearExceptions()'],
  ['Save', 'vim9debug#Dispatch("WriteSessionFile")'],
  ['Load', 'vim9debug#Dispatch("ReadSessionFile")'],
]

legacy def vim9debug#breakpoints#Buffer(): number
  return s_buf
enddef

legacy def vim9debug#breakpoints#Window(): number
  return s_win
enddef

legacy def vim9debug#breakpoints#Buttons(): list<list<string>>
  return deepcopy(BUTTONS)
enddef

legacy def vim9debug#breakpoints#Items(): list<dict<any>>
  return deepcopy(s_items)
enddef

def SetupMappings(buf: number): void
  var mappings = vim9debug#settings#Mappings('breakpoints')
  var handlers: dict<string> = {
    toggle: 'vim9debug#breakpoints#ToggleSelected()',
    toggle_all: 'vim9debug#breakpoints#ToggleAll()',
    delete: 'vim9debug#breakpoints#DeleteSelected()',
    edit: 'vim9debug#breakpoints#EditSelected()',
    jump_to: 'vim9debug#breakpoints#Jump()',
  }
  for [key_name, handler] in items(handlers)
    for key in get(mappings, key_name, [])
      execute 'nnoremap <silent> <buffer=' .. buf .. '> ' .. key
        .. ' <Cmd>call ' .. handler .. '<CR>'
    endfor
  endfor
enddef

legacy def vim9debug#breakpoints#Start(sid: number, show: bool = true): number
  if s_buf <= 0 || !bufexists(s_buf)
    s_buf = vim9debug#ui#ScratchBuffer(vim9debug#ui#BufferName('Breakpoints'))
    SetupMappings(s_buf)
  endif
  if show
    vim9debug#breakpoints#Show()
  endif
  return s_buf
enddef

legacy def vim9debug#breakpoints#Stop(): void
  s_buf = 0
  s_win = 0
  s_items = []
enddef

# Create (or focus) the breakpoints window.
legacy def vim9debug#breakpoints#Show(): number
  if s_win > 0 && win_id2tabwin(s_win)[0] > 0
    win_gotoid(s_win)
    return s_win
  endif
  if s_buf <= 0 || !bufexists(s_buf)
    s_buf = vim9debug#ui#ScratchBuffer(vim9debug#ui#BufferName('Breakpoints'))
    SetupMappings(s_buf)
  endif

  var code_win = vim9debug#ui#Window('code')
  if code_win > 0
    win_gotoid(code_win)
  endif
  execute 'noautocmd botright split'
  s_win = win_getid()
  win_execute(s_win, 'resize ' .. vim9debug#settings#Int('bottombar_height'))
  execute 'noautocmd buffer ' .. s_buf
  setwinvar(s_win, '&winfixheight', 1)
  vim9debug#ui#SetBreakpointsWindow(s_win)
  vim9debug#ui#SetButtons('breakpoints', BUTTONS)
  vim9debug#ui#RenderWinBar(s_win)
  vim9debug#breakpoints#Render()
  return s_win
enddef

legacy def vim9debug#breakpoints#Close(): bool
  if s_win > 0 && win_id2tabwin(s_win)[0] > 0
    win_gotoid(s_win)
    silent! close
  endif
  s_win = 0
  vim9debug#ui#SetBreakpointsWindow(0)
  return true
enddef

legacy def vim9debug#breakpoints#Toggle(): bool
  if s_win > 0 && win_id2tabwin(s_win)[0] > 0
    return vim9debug#breakpoints#Close()
  endif
  return vim9debug#breakpoints#Show() > 0
enddef

# ------------------------------------------------------------------ rendering

def FormatItem(item: dict<any>): string
  var prefix = ''
  if get(item, 'type', 'L') ==# 'L'
    prefix = fnamemodify(get(item, 'file', ''), ':t') .. ':' .. get(item, 'line', 0) .. ' '
  endif
  var text = get(item, 'text', '')
  var suffix = get(item, 'enabled', true) ? '' : ' [disabled]'
  if has_key(item, 'verified') && !get(item, 'verified', true)
    suffix ..= ' [unverified]'
  endif
  return prefix .. text .. suffix
enddef

legacy def vim9debug#breakpoints#Render(): bool
  if s_buf <= 0 || !bufexists(s_buf)
    return false
  endif
  var lines: list<string> = []
  for item in s_items
    lines->add(FormatItem(item))
  endfor
  setbufvar(s_buf, '&modifiable', true)
  deletebufline(s_buf, 1, '$')
  setbufline(s_buf, 1, lines)
  setbufvar(s_buf, '&modifiable', false)
  return true
enddef

legacy def vim9debug#breakpoints#Contents(): string
  if s_buf <= 0 || !bufexists(s_buf)
    return ''
  endif
  return join(getbufline(s_buf, 1, '$'), "\n")
enddef

legacy def vim9debug#breakpoints#SetItems(items: list<dict<any>>): void
  s_items = deepcopy(items)
  vim9debug#breakpoints#Render()
enddef

# ------------------------------------------------------------------ mutations

legacy def vim9debug#breakpoints#Add(file: string, line: number, text: string = '', kind: string = 'vim9debugBP'): dict<any>
  var item: dict<any> = {
    id: s_next_id,
    type: 'L',
    file: fnamemodify(file, ':p'),
    line: line,
    text: text,
    kind: kind,
    enabled: true,
    sign_id: s_next_id,
  }
  s_next_id += 1
  s_items->add(item)
  if filereadable(item.file)
    vim9debug#signs#PlaceBreakpoint(item.sign_id, item.file, item.line, kind)
  endif
  vim9debug#breakpoints#Render()
  return item
enddef

legacy def vim9debug#breakpoints#Remove(id: number): bool
  var idx = -1
  for i in range(len(s_items))
    if get(s_items[i], 'id', -1) == id
      idx = i
      break
    endif
  endfor
  if idx < 0
    return false
  endif
  var item = s_items[idx]
  vim9debug#signs#Unplace(get(item, 'sign_id', id), 'Vim9DebugBP')
  remove(s_items, idx)
  vim9debug#breakpoints#Render()
  return true
enddef

legacy def vim9debug#breakpoints#Clear(): void
  for item in s_items
    vim9debug#signs#Unplace(get(item, 'sign_id', 0), 'Vim9DebugBP')
  endfor
  s_items = []
  vim9debug#breakpoints#Render()
enddef

# Exception breakpoints are owned by the DAP layer; nothing to clear here.
legacy def vim9debug#breakpoints#ClearExceptions(): bool
  s_exception_filters = []
  var sent = vim9debug#breakpoints#SendExceptionBreakpoints()
  vim9debug#ui#Message(sent
    ? 'exception breakpoints cleared'
    : 'exception breakpoints cleared (no active session)')
  return true
enddef

legacy def vim9debug#breakpoints#SelectedLine(): number
  if s_buf <= 0 || !bufexists(s_buf)
    return 0
  endif
  if bufnr('%') != s_buf
    return 0
  endif
  return line('.')
enddef

legacy def vim9debug#breakpoints#Selected(): dict<any>
  var lnum = vim9debug#breakpoints#SelectedLine()
  if lnum <= 0 || lnum > len(s_items)
    return {}
  endif
  return deepcopy(s_items[lnum - 1])
enddef

legacy def vim9debug#breakpoints#DeleteSelected(): bool
  var item = vim9debug#breakpoints#Selected()
  if empty(item)
    return false
  endif
  return vim9debug#breakpoints#Remove(item.id)
enddef

legacy def vim9debug#breakpoints#ToggleSelected(): bool
  var item = vim9debug#breakpoints#Selected()
  if empty(item)
    return false
  endif
  var idx = vim9debug#breakpoints#SelectedLine() - 1
  s_items[idx].enabled = !get(s_items[idx], 'enabled', true)
  if s_items[idx].enabled
    if filereadable(s_items[idx].file)
      vim9debug#signs#PlaceBreakpoint(s_items[idx].sign_id, s_items[idx].file,
                                      s_items[idx].line, 'vim9debugBP')
    endif
  else
    vim9debug#signs#Unplace(s_items[idx].sign_id, 'Vim9DebugBP')
    if filereadable(s_items[idx].file)
      vim9debug#signs#PlaceBreakpoint(s_items[idx].sign_id, s_items[idx].file,
                                      s_items[idx].line, 'vim9debugBPDisabled')
    endif
  endif
  vim9debug#breakpoints#Render()
  return true
enddef

legacy def vim9debug#breakpoints#ToggleAll(): bool
  for item in s_items
    item.enabled = !get(item, 'enabled', true)
    vim9debug#signs#Unplace(get(item, 'sign_id', 0), 'Vim9DebugBP')
    if item.enabled && filereadable(get(item, 'file', ''))
      vim9debug#signs#PlaceBreakpoint(item.sign_id, item.file, item.line, 'vim9debugBP')
    elseif filereadable(get(item, 'file', ''))
      vim9debug#signs#PlaceBreakpoint(item.sign_id, item.file, item.line,
                                       'vim9debugBPDisabled')
    endif
  endfor
  vim9debug#breakpoints#Render()
  return true
enddef

legacy def vim9debug#breakpoints#EditSelected(): bool
  var item = vim9debug#breakpoints#Selected()
  if empty(item)
    return false
  endif
  vim9debug#ui#Message('editing breakpoint options requires the DAP layer')
  return false
enddef

legacy def vim9debug#breakpoints#AddAdvancedLine(): bool
  var spec = ''
  try
    spec = input('Breakpoint file:line> ')
  catch
    vim9debug#ui#Message('cannot read the breakpoint location', true)
    return false
  endtry
  if spec == ''
    return false
  endif
  var match = matchlist(spec, '^\(.\{-}\):\(\d\+\)$')
  if empty(match)
    vim9debug#ui#Message('expected file:line', true)
    return false
  endif
  var condition = ''
  try
    condition = input('Condition (empty for none)> ')
  catch
    condition = ''
  endtry
  var item = vim9debug#breakpoints#Add(match[1], str2nr(match[2]), condition,
    condition == '' ? 'vim9debugBP' : 'vim9debugBPCond')
  vim9debug#breakpoints#SyncToAdapter()
  return !empty(item)
enddef

legacy def vim9debug#breakpoints#AddAdvancedFunction(): bool
  var name = ''
  try
    name = input('Function> ')
  catch
    vim9debug#ui#Message('cannot read the function name', true)
    return false
  endtry
  if name == ''
    return false
  endif
  s_items->add({
    id: s_next_id,
    type: 'F',
    file: '',
    line: 0,
    text: name,
    kind: 'vim9debugBP',
    enabled: true,
    sign_id: 0,
  })
  s_next_id += 1
  vim9debug#breakpoints#Render()
  vim9debug#breakpoints#SyncToAdapter()
  return true
enddef

legacy def vim9debug#breakpoints#Jump(): bool
  var item = vim9debug#breakpoints#Selected()
  if empty(item) || str2nr(vim9debug#dap#Str(get(item, 'line', 0))) <= 0
    return false
  endif
  return vim9debug#code#JumpTo(item.file, str2nr(vim9debug#dap#Str(item.line)))
enddef

# ------------------------------------------------------ DAP breakpoint sync
#
# The breakpoints window is the source of truth in the editor; the adapter only
# sees what is pushed by setBreakpoints/setFunctionBreakpoints and reports back
# through the `breakpoint` event (verified / moved / unverified).

var s_exception_filters: list<string> = []
var s_synced_files: list<string> = []
var s_sent_functions = false
var s_last_event: dict<any> = {}

def NormalizeFile(path: string): string
  return path == '' ? '' : fnamemodify(path, ':p')
enddef

# {file: [{line, condition?, logMessage?}, ...]} for setBreakpoints.
legacy def vim9debug#breakpoints#SourceBreakpoints(): dict<any>
  var grouped: dict<any> = {}
  for item in s_items
    if !get(item, 'enabled', true)
      continue
    endif
    if get(item, 'type', 'L') !=# 'L'
      continue
    endif
    var kind = vim9debug#dap#Str(get(item, 'kind', 'vim9debugBP'))
    var line = str2nr(vim9debug#dap#Str(get(item, 'line', 0)))
    var file = NormalizeFile(vim9debug#dap#Str(get(item, 'file', '')))
    if line <= 0 || file == ''
      continue
    endif
    var breakpoint: dict<any> = {line: line}
    var text = vim9debug#dap#Str(get(item, 'text', ''))
    if kind ==# 'vim9debugBPCond' && text != ''
      breakpoint.condition = text
    elseif kind ==# 'vim9debugBPLog' && text != ''
      breakpoint.logMessage = text
    endif
    if !has_key(grouped, file)
      grouped[file] = []
    endif
    grouped[file]->add(breakpoint)
  endfor
  return grouped
enddef

legacy def vim9debug#breakpoints#FunctionBreakpoints(): list<dict<any>>
  var names: list<dict<any>> = []
  for item in s_items
    if get(item, 'type', 'L') !=# 'F'
      continue
    endif
    if !get(item, 'enabled', true)
      continue
    endif
    var name = vim9debug#dap#Str(get(item, 'text', ''))
    if name != ''
      names->add({name: name})
    endif
  endfor
  return names
enddef

legacy def vim9debug#breakpoints#SyncToAdapter(): bool
  if !vim9debug#session#IsActive()
    return false
  endif
  var grouped = vim9debug#breakpoints#SourceBreakpoints()
  var sent = false
  for [file, breakpoints] in items(grouped)
    var lines: list<number> = []
    for breakpoint in breakpoints
      lines->add(str2nr(vim9debug#dap#Str(get(breakpoint, 'line', 0))))
    endfor
    vim9debug#session#Send('setBreakpoints', {
      source: {path: file, name: fnamemodify(file, ':t')},
      breakpoints: breakpoints,
      lines: lines,
      sourceModified: false,
    },
      'vim9debug#breakpoints#OnSetBreakpoints',
      'vim9debug#session#OnRequestError',
      [file], [])
    sent = true
  endfor
  # A file whose last breakpoint was deleted has to be cleared explicitly.
  for file in s_synced_files
    if !has_key(grouped, file)
      vim9debug#session#Send('setBreakpoints', {
        source: {path: file, name: fnamemodify(file, ':t')},
        breakpoints: [],
      },
        'vim9debug#breakpoints#OnSetBreakpoints',
        'vim9debug#session#OnRequestError',
        [file], [])
      sent = true
    endif
  endfor
  s_synced_files = keys(grouped)

  var functions = vim9debug#breakpoints#FunctionBreakpoints()
  if !empty(functions) || s_sent_functions
    vim9debug#session#Send('setFunctionBreakpoints', {breakpoints: functions},
      '', 'vim9debug#session#OnRequestError')
    s_sent_functions = !empty(functions)
  endif
  return sent
enddef

legacy def vim9debug#breakpoints#OnSetBreakpoints(body: dict<any>, file: string): void
  var results: any = get(body, 'breakpoints', [])
  if type(results) != v:t_list
    return
  endif
  var target = NormalizeFile(file)
  for result in results
    var line = str2nr(vim9debug#dap#Str(get(result, 'line', 0)))
    var verified = false
    if get(result, 'verified', false)
      verified = true
    endif
    for item in s_items
      if NormalizeFile(vim9debug#dap#Str(get(item, 'file', ''))) !=# target
        continue
      endif
      if str2nr(vim9debug#dap#Str(get(item, 'line', 0))) != line
        continue
      endif
      item.verified = verified
      if has_key(result, 'message')
        item.message = vim9debug#dap#Str(result.message)
      endif
    endfor
  endfor
  vim9debug#breakpoints#Render()
enddef

# DAP `breakpoint` event: the adapter verified/moved/invalidated a breakpoint.
legacy def vim9debug#breakpoints#OnBreakpointEvent(body: dict<any>): void
  s_last_event = deepcopy(body)
  var breakpoint: any = get(body, 'breakpoint', {})
  if type(breakpoint) != v:t_dict
    return
  endif
  var source: any = get(breakpoint, 'source', {})
  var file = ''
  if type(source) == v:t_dict
    file = NormalizeFile(vim9debug#dap#Str(get(source, 'path', '')))
  endif
  var line = str2nr(vim9debug#dap#Str(get(breakpoint, 'line', 0)))
  var verified = false
  if get(breakpoint, 'verified', false)
    verified = true
  endif
  for item in s_items
    if file != '' && NormalizeFile(vim9debug#dap#Str(get(item, 'file', ''))) !=# file
      continue
    endif
    if line > 0 && str2nr(vim9debug#dap#Str(get(item, 'line', 0))) != line
      continue
    endif
    item.verified = verified
    if has_key(breakpoint, 'message')
      item.message = vim9debug#dap#Str(breakpoint.message)
    endif
  endfor
  vim9debug#breakpoints#Render()
enddef

legacy def vim9debug#breakpoints#LastEvent(): dict<any>
  return deepcopy(s_last_event)
enddef

legacy def vim9debug#breakpoints#SetExceptions(filters: list<string>): void
  s_exception_filters = copy(filters)
enddef

legacy def vim9debug#breakpoints#ExceptionFilters(): list<string>
  return copy(s_exception_filters)
enddef

legacy def vim9debug#breakpoints#SendExceptionBreakpoints(): bool
  if !vim9debug#session#IsActive()
    return false
  endif
  vim9debug#session#Send('setExceptionBreakpoints',
    {filters: copy(s_exception_filters)}, '', 'vim9debug#session#OnRequestError')
  return true
enddef
