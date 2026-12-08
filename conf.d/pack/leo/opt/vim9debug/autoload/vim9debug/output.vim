vim9script
# vim9debug: Output view.
#
# The fifth main window: a "tabbed" output window. Every category has its own
# hidden buffer; the WinBar shows one button per category, with a `*` suffix
# when the category received output while it was not the visible one (exactly
# like the original OutputView).
#
# Categories mirror the original BUFFER_MAP: console/stdout/output all map to
# "Console", stderr has its own tab, and the plugin log gets its own tab
# ("Vim9Debug" instead of the original "Vimspector").

const CATEGORY_MAP: dict<string> = {
  console: 'Console',
  stdout: 'Console',
  output: 'Console',
  stderr: 'stderr',
  log: 'Vim9Debug',
  server: 'Server',
  telemetry: 'Vim9Debug',
}

const CATEGORIES: list<string> = ['Console', 'stderr', 'Server', 'Vim9Debug']

var s_buffers: dict<number> = {}
var s_flags: dict<bool> = {}
var s_win = 0
var s_active = 'Console'

legacy def vim9debug#output#Categories(): list<string>
  return copy(CATEGORIES)
enddef

legacy def vim9debug#output#Category(name: string): string
  return get(CATEGORY_MAP, name, name)
enddef

legacy def vim9debug#output#Start(sid: number, win: number): bool
  s_win = win
  s_buffers = {}
  s_flags = {}
  var ok = true
  for category in CATEGORIES
    var buf = vim9debug#ui#ScratchBuffer(vim9debug#ui#BufferName('Output.' .. category))
    s_buffers[category] = buf
    s_flags[category] = false
    ok = ok && buf > 0
  endfor
  Show('Console')
  vim9debug#ui#SetWinFix(win, 'winfixheight')
  return ok
enddef

legacy def vim9debug#output#Stop(): void
  s_buffers = {}
  s_flags = {}
  s_win = 0
  s_active = 'Console'
enddef

legacy def vim9debug#output#Window(): number
  return s_win
enddef

legacy def vim9debug#output#Active(): string
  return s_active
enddef

legacy def vim9debug#output#Buffer(category: string = ''): number
  var cat = category == '' ? s_active : vim9debug#output#Category(category)
  return get(s_buffers, cat, 0)
enddef

legacy def vim9debug#output#Flags(): dict<any>
  return copy(s_flags)
enddef

def Show(category: string): bool
  var cat = vim9debug#output#Category(category)
  var buf = get(s_buffers, cat, 0)
  if buf <= 0
    return false
  endif
  s_active = cat
  s_flags[cat] = false
  vim9debug#ui#ShowBuffer(s_win, buf)
  vim9debug#ui#SetButtons('output', Buttons())
  vim9debug#ui#RenderWinBar(s_win)
  return true
enddef

def Buttons(): list<list<string>>
  var buttons: list<list<string>> = []
  for category in CATEGORIES
    var label = category
    if get(s_flags, category, false)
      label ..= '*'
    endif
    buttons->add([label, 'vim9debug#output#Show(' .. vim9debug#dap#Str(category) .. ')'])
  endfor
  return buttons
enddef

legacy def vim9debug#output#Show(category: string = ''): bool
  return Show(category)
enddef

legacy def vim9debug#output#Next(): bool
  var idx = index(CATEGORIES, s_active)
  return Show(CATEGORIES[(idx + 1) % len(CATEGORIES)])
enddef

def Ensure(category: string): number
  var cat = vim9debug#output#Category(category)
  if !has_key(s_buffers, cat)
    s_buffers[cat] = vim9debug#ui#ScratchBuffer(vim9debug#ui#BufferName('Output.' .. cat))
    s_flags[cat] = false
  endif
  return get(s_buffers, cat, 0)
enddef

legacy def vim9debug#output#Append(category: string, lines: list<string>): bool
  var buf = Ensure(category)
  if buf <= 0 || !bufexists(buf)
    return false
  endif
  var cat = vim9debug#output#Category(category)
  setbufvar(buf, '&modifiable', true)
  if getbufline(buf, 1, '$') == ['']
    setbufline(buf, 1, lines)
  else
    appendbufline(buf, '$', lines)
  endif
  setbufvar(buf, '&modifiable', false)
  if cat != s_active
    s_flags[cat] = true
    vim9debug#ui#SetButtons('output', Buttons())
    if s_win > 0 && win_getid() == s_win
      vim9debug#ui#RenderWinBar(s_win)
    endif
  endif
  return true
enddef

legacy def vim9debug#output#Contents(category: string = ''): list<string>
  var buf = vim9debug#output#Buffer(category)
  if buf <= 0 || !bufexists(buf)
    return []
  endif
  return getbufline(buf, 1, '$')
enddef

legacy def vim9debug#output#Render(category: string, lines: list<string>): bool
  var buf = Ensure(category)
  if buf <= 0 || !bufexists(buf)
    return false
  endif
  setbufvar(buf, '&modifiable', true)
  deletebufline(buf, 1, '$')
  setbufline(buf, 1, lines)
  setbufvar(buf, '&modifiable', false)
  return true
enddef

legacy def vim9debug#output#WinBar(): list<list<string>>
  return Buttons()
enddef

legacy def vim9debug#output#CompleteOutput(lead: string, cmd: string, pos: number): list<string>
  var matches: list<string> = []
  for category in CATEGORIES
    if lead == '' || stridx(tolower(category), tolower(lead)) == 0
      matches->add(category)
    endif
  endfor
  return matches
enddef

# ------------------------------------------------------- DAP output events
#
# Adapter output arrives as `output` events with a category (stdout, stderr,
# console, telemetry) and a chunk of text. The chunk usually ends with a
# newline; that trailing newline must not create an empty line in the buffer.

legacy def vim9debug#output#OnOutputEvent(body: dict<any>): bool
  var raw_category = vim9debug#dap#Str(get(body, 'category', 'console'))
  var category = vim9debug#output#Category(raw_category)
  var text = vim9debug#dap#Str(get(body, 'output', ''))
  var lines = split(text, "\n", true)
  if !empty(lines) && lines[-1] == ''
    remove(lines, -1)
  endif
  if empty(lines)
    return false
  endif
  if get(body, 'group', '') ==# 'start'
    lines->insert('--- ' .. raw_category .. ' ---', 0)
  endif
  return vim9debug#output#Append(category, lines)
enddef

legacy def vim9debug#output#AdapterStderr(text: string): bool
  var lines = split(text, "\n", true)
  if !empty(lines) && lines[-1] == ''
    remove(lines, -1)
  endif
  if empty(lines)
    return false
  endif
  return vim9debug#output#Append('stderr', lines)
enddef

legacy def vim9debug#output#Clear(category: string = ''): bool
  var target = category == '' ? s_active : vim9debug#output#Category(category)
  var buf = get(s_buffers, target, 0)
  if buf <= 0 || !bufexists(buf)
    return false
  endif
  setbufvar(buf, '&modifiable', true)
  deletebufline(buf, 1, '$')
  setbufvar(buf, '&modifiable', false)
  s_flags[target] = false
  vim9debug#ui#SetButtons('output', Buttons())
  return true
enddef
