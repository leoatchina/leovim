vim9script
# vim9debug: UI shell.
#
# Reproduces the "5 + 2" workspace of the original vimspector:
#
#   main windows : Variables, Watches, StackTrace, Code, Output
#   floating     : Eval popup (also used as balloon tooltip),
#                  Breakpoints window
#
# and the layout algorithm (auto / horizontal / vertical) with the very same
# size formulas as the original:
#
#   auto: min_width  = sidebar_width + 1 + 2 + 3 + code_minwidth + 1
#                      + terminal_minwidth
#         min_height = code_minheight + 1 + topbar_height + 1
#                      + bottombar_height + 1 + 2
#
# The public API keeps the required `vim9debug#` prefix; the implementation is
# plain Vim9 (`def`), which is why the entry points are declared with `legacy
# def` - Vim forbids `#` in names of Vim9 `def` functions (E1263) but allows it
# for `legacy def` inside a `vim9script` file.

const MAIN_VIEWS = ['variables', 'watches', 'stack_trace', 'code', 'output']

var s_state: dict<any> = {
  active: false,
  session_id: 0,
  tabnr: -1,
  mode: '',
  windows: {},
  buffers: {},
  winbar_buttons: {},
  eval_popup: 0,
  hover_popup: 0,
  breakpoints_win: 0,
}

# ---------------------------------------------------------------- state access

legacy def vim9debug#ui#State(): dict<any>
  return s_state
enddef

legacy def vim9debug#ui#SessionId(): number
  return s_state.session_id
enddef

legacy def vim9debug#ui#TabNr(): number
  return s_state.tabnr
enddef

legacy def vim9debug#ui#Mode(): string
  return s_state.mode
enddef

legacy def vim9debug#ui#Views(): list<string>
  return copy(MAIN_VIEWS)
enddef

legacy def vim9debug#ui#IsActive(): bool
  if !s_state.active
    return false
  endif
  var code = get(s_state.windows, 'code', 0)
  if code <= 0 || win_id2tabwin(code)[0] <= 0
    return false
  endif
  return true
enddef

legacy def vim9debug#ui#Window(name: string): number
  return get(s_state.windows, name, 0)
enddef

legacy def vim9debug#ui#Windows(): dict<any>
  return copy(s_state.windows)
enddef

legacy def vim9debug#ui#Buffer(name: string): number
  return get(s_state.buffers, name, 0)
enddef

legacy def vim9debug#ui#WindowName(winid: number): string
  for [name, id] in items(s_state.windows)
    if id == winid
      return name
    endif
  endfor
  if s_state.breakpoints_win > 0 && s_state.breakpoints_win == winid
    return 'breakpoints'
  endif
  return ''
enddef

legacy def vim9debug#ui#Focus(name: string): bool
  var win = get(s_state.windows, name, 0)
  if win <= 0
    return false
  endif
  return win_gotoid(win) != 0
enddef

legacy def vim9debug#ui#Goto(name: string): bool
  return vim9debug#ui#Focus(name)
enddef

legacy def vim9debug#ui#Message(msg: string, is_error: bool = false): void
  if is_error
    echohl ErrorMsg
  endif
  echomsg 'vim9debug: ' .. msg
  if is_error
    echohl None
  endif
enddef

# ------------------------------------------------------------- layout formulas

legacy def vim9debug#ui#AutoMode(columns: number = 0, lines: number = 0): string
  var cols = columns > 0 ? columns : &columns
  var rows = lines > 0 ? lines : &lines
  var min_width = vim9debug#settings#Int('sidebar_width')
    + 1 + 2 + 3
    + vim9debug#settings#Int('code_minwidth')
    + 1
    + vim9debug#settings#Int('terminal_minwidth')
  var min_height = vim9debug#settings#Int('code_minheight') + 1
    + vim9debug#settings#Int('topbar_height') + 1
    + vim9debug#settings#Int('bottombar_height') + 1
    + 2
  var mode = 'horizontal'
  if cols < min_width
    mode = 'vertical'
  endif
  if rows < min_height
    mode = 'horizontal'
  endif
  return mode
enddef

legacy def vim9debug#ui#MinWidth(): number
  return vim9debug#settings#Int('sidebar_width') + 1 + 2 + 3
    + vim9debug#settings#Int('code_minwidth') + 1
    + vim9debug#settings#Int('terminal_minwidth')
enddef

legacy def vim9debug#ui#MinHeight(): number
  return vim9debug#settings#Int('code_minheight') + 1
    + vim9debug#settings#Int('topbar_height') + 1
    + vim9debug#settings#Int('bottombar_height') + 1
    + 2
enddef

# ------------------------------------------------------------------- start/stop

legacy def vim9debug#ui#Start(mode: string = ''): number
  if vim9debug#ui#IsActive()
    vim9debug#ui#Focus('code')
    return s_state.session_id
  endif
  s_state.session_id += 1
  vim9debug#signs#Define()
  s_state.active = true
  s_state.windows = {}
  s_state.buffers = {}
  s_state.winbar_buttons = {}

  execute 'tab split'
  s_state.tabnr = tabpagenr()

  var requested = mode
  if requested == ''
    requested = vim9debug#settings#String('ui_mode', 'auto')
  endif
  if requested ==# 'auto'
    requested = vim9debug#ui#AutoMode()
  endif
  if requested !=# 'vertical'
    requested = 'horizontal'
  endif

  if requested ==# 'vertical'
    LayoutVertical(s_state.session_id)
  else
    LayoutHorizontal(s_state.session_id)
  endif
  s_state.mode = requested
  vim9debug#ui#RenderAllWinBars()
  FinalizeSizes()

  InstallAutocmds()
  vim9debug#ui#SyncGlobals()
  execute 'doautocmd <nomodeline> User Vim9DebugUICreated'
  return s_state.session_id
enddef

def RecordWindow(name: string, winid: number): void
  s_state.windows[name] = winid
enddef

# Re-apply the one-third sizes once all windows, buffers and WinBar rows exist:
# rendering a WinBar row can change window heights, so the final pass keeps the
# sidebar (horizontal) or the top bar (vertical) at equal thirds.
def FinalizeSizes(): void
  var vars = get(s_state.windows, 'variables', 0)
  var watch = get(s_state.windows, 'watches', 0)
  var stack = get(s_state.windows, 'stack_trace', 0)
  if vars <= 0 || watch <= 0 || stack <= 0
    return
  endif
  var horizontal = s_state.mode !=# 'vertical'
  var total: number
  if horizontal
    total = winheight(vars) + winheight(watch) + winheight(stack)
  else
    total = winwidth(vars) + winwidth(watch) + winwidth(stack)
  endif
  var one_third = total / 3
  if one_third < 1
    one_third = 1
  endif
  var remainder = total - 2 * one_third
  if remainder < 1
    remainder = 1
  endif
  if horizontal
    win_execute(stack, 'resize ' .. one_third)
    win_execute(watch, 'resize ' .. one_third)
    win_execute(vars, 'resize ' .. remainder)
  else
    win_execute(stack, 'vertical resize ' .. one_third)
    win_execute(watch, 'vertical resize ' .. one_third)
    win_execute(vars, 'vertical resize ' .. remainder)
  endif
enddef

def LayoutHorizontal(sid: number): void
  var code_win = win_getid()

  # Left column: Variables (top), Watches (middle), StackTrace (bottom).
  execute 'topleft vertical new'
  var stack_win = win_getid()
  win_execute(stack_win, 'vertical resize ' .. vim9debug#settings#Int('sidebar_width'))
  execute 'leftabove new'
  var watch_win = win_getid()
  execute 'leftabove new'
  var vars_win = win_getid()

  # The original gives each sidebar window one third of the sidebar height; Vim
  # rounds the division, so the remaining rows go to the top window.
  var total = winheight(vars_win) + winheight(watch_win) + winheight(stack_win)
  var one_third = total / 3
  if one_third < 1
    one_third = 1
  endif
  var remainder = total - 2 * one_third
  if remainder < 1
    remainder = 1
  endif
  win_execute(stack_win, 'resize ' .. one_third)
  win_execute(watch_win, 'resize ' .. one_third)
  win_execute(vars_win, 'resize ' .. remainder)
  for win in [vars_win, watch_win, stack_win]
    setwinvar(win, '&winfixheight', 1)
  endfor

  RecordWindow('code', code_win)
  RecordWindow('stack_trace', stack_win)
  RecordWindow('watches', watch_win)
  RecordWindow('variables', vars_win)

  vim9debug#code#Start(sid, code_win)
  vim9debug#stack_trace#Start(sid, stack_win)
  vim9debug#variables#Start(sid, vars_win, watch_win)

  # Bottom bar: Output below the code window.
  win_gotoid(code_win)
  execute 'rightbelow new'
  var output_win = win_getid()
  win_execute(output_win, 'resize ' .. vim9debug#settings#Int('bottombar_height'))
  RecordWindow('output', output_win)
  vim9debug#output#Start(sid, output_win)

  win_gotoid(code_win)
enddef

def LayoutVertical(sid: number): void
  var code_win = win_getid()

  # Top bar: StackTrace, then Watches and Variables side by side, each 1/3 of
  # the available width.
  execute 'topleft new'
  var stack_win = win_getid()
  win_execute(stack_win, 'resize ' .. vim9debug#settings#Int('topbar_height'))
  execute 'leftabove vertical new'
  var watch_win = win_getid()
  execute 'leftabove vertical new'
  var vars_win = win_getid()

  # Each of the three top windows gets one third of the available width; Vim
  # rounds, so the remaining columns go to the left-most window.
  var total = winwidth(vars_win) + winwidth(watch_win) + winwidth(stack_win)
  var one_third = total / 3
  if one_third < 1
    one_third = 1
  endif
  var remainder = total - 2 * one_third
  if remainder < 1
    remainder = 1
  endif
  win_execute(stack_win, 'vertical resize ' .. one_third)
  win_execute(watch_win, 'vertical resize ' .. one_third)
  win_execute(vars_win, 'vertical resize ' .. remainder)
  for win in [vars_win, watch_win, stack_win]
    setwinvar(win, '&winfixwidth', 1)
  endfor

  RecordWindow('code', code_win)
  RecordWindow('stack_trace', stack_win)
  RecordWindow('watches', watch_win)
  RecordWindow('variables', vars_win)

  vim9debug#code#Start(sid, code_win)
  vim9debug#stack_trace#Start(sid, stack_win)
  vim9debug#variables#Start(sid, vars_win, watch_win)

  win_gotoid(code_win)
  execute 'rightbelow new'
  var output_win = win_getid()
  win_execute(output_win, 'resize ' .. vim9debug#settings#Int('bottombar_height'))
  RecordWindow('output', output_win)
  vim9debug#output#Start(sid, output_win)

  win_gotoid(code_win)
enddef

def InstallAutocmds(): void
  augroup Vim9DebugUI
    autocmd!
    autocmd WinEnter,BufWinEnter,TabEnter * call vim9debug#ui#OnWinEnter()
  augroup END
enddef

def RemoveAutocmds(): void
  augroup Vim9DebugUI
    autocmd!
  augroup END
enddef

legacy def vim9debug#ui#OnWinEnter(): void
  if !s_state.active
    return
  endif
  if vim9debug#ui#WindowName(win_getid()) == ''
    return
  endif
  vim9debug#ui#RenderWinBar()
enddef

legacy def vim9debug#ui#OnTabClosed(tabarg: any): void
  if !s_state.active
    return
  endif
  var closed = str2nr(string(tabarg))
  if closed > 0 && closed != s_state.tabnr
    return
  endif
  # The debug tab is gone: drop all state without trying to close it again.
  Teardown(false)
enddef

# ---------------------------------------------------------------- buffers/wins

legacy def vim9debug#ui#BufferName(kind: string): string
  return 'Vim9Debug.' .. kind .. '.' .. s_state.session_id
enddef

legacy def vim9debug#ui#ScratchBuffer(name: string): number
  var buf = bufadd(name)
  buf = bufnr(name)
  setbufvar(buf, '&buftype', 'nofile')
  setbufvar(buf, '&bufhidden', 'hide')
  setbufvar(buf, '&swapfile', false)
  setbufvar(buf, '&buflisted', false)
  setbufvar(buf, '&modeline', false)
  setbufvar(buf, '&undolevels', -1)
  bufload(buf)
  s_state.buffers[name] = buf
  return buf
enddef

legacy def vim9debug#ui#ShowBuffer(winid: number, buf: number): bool
  if winid <= 0 || buf <= 0 || !bufexists(buf)
    return false
  endif
  if !win_gotoid(winid)
    return false
  endif
  execute 'noautocmd buffer ' .. buf
  return true
enddef

legacy def vim9debug#ui#SetWinFix(winid: number, option: string): void
  if winid > 0
    setwinvar(winid, '&' .. option, 1)
  endif
enddef

# ------------------------------------------------------------------- winbar

legacy def vim9debug#ui#SetButtons(view: string, buttons: list<list<string>>): void
  s_state.winbar_buttons[view] = copy(buttons)
  var win = get(s_state.windows, view, 0)
  if win > 0 && win == win_getid()
    vim9debug#ui#RenderWinBar(win)
  endif
enddef

legacy def vim9debug#ui#Buttons(view: string): list<list<string>>
  return deepcopy(get(s_state.winbar_buttons, view, []))
enddef

legacy def vim9debug#ui#RenderWinBar(winid: number = 0): bool
  var win = winid == 0 ? win_getid() : winid
  var view = vim9debug#ui#WindowName(win)
  if view == ''
    return false
  endif
  return RenderButtons(win, get(s_state.winbar_buttons, view, []))
enddef

legacy def vim9debug#ui#RenderAllWinBars(): void
  for [view, win] in items(s_state.windows)
    RenderButtons(win, get(s_state.winbar_buttons, view, []))
  endfor
enddef

legacy def vim9debug#ui#ClearWinBar(): void
  silent! nunmenu WinBar
enddef

# The original renders the WinBar entries as a `WinBar` menu (Vim's window
# toolbar), one numbered entry per button, re-created whenever a debug window
# is entered. Menu labels are escaped like the original does.
def RenderButtons(win: number, buttons: list<list<string>>): bool
  if !vim9debug#settings#Bool('enable_winbar', true)
    return false
  endif
  if win <= 0
    return false
  endif
  silent! nunmenu WinBar
  var idx = 0
  for button in buttons
    idx += 1
    var label: string = button[0]
    var action: string = button[1]
    execute 'nnoremenu <silent> 1.' .. idx .. ' WinBar.'
      .. escape(label, ' \|') .. ' :call ' .. action .. '<CR>'
  endfor
  return true
enddef

# ---------------------------------------------------------------- eval popup

legacy def vim9debug#ui#EvalPopup(lines: list<string>, is_hover: bool = false): number
  vim9debug#ui#CloseEvalPopup()
  var config: dict<any> = {
    wrap: false,
    filtermode: 'n',
    maxwidth: 80,
    maxheight: 20,
    minwidth: 1,
    minheight: 1,
    scrollbar: 1,
    border: [],
    padding: [0, 1, 0, 1],
    drag: 1,
    resize: 1,
    close: 'button',
    cursorline: true,
    mapping: false,
    highlight: 'Vim9DebugEvalPopup',
  }
  if &ambiwidth ==# 'single' && &encoding ==# 'utf-8'
    config.borderchars = ['─', '│', '─', '│', '╭', '╮', '╛', '╰']
  endif
  var id: number
  if is_hover
    id = popup_beval(lines, config)
  else
    id = popup_atcursor(lines, config)
  endif
  s_state.eval_popup = id
  vim9debug#ui#SyncGlobals()
  return id
enddef

legacy def vim9debug#ui#EvalPopupId(): number
  return s_state.eval_popup
enddef

legacy def vim9debug#ui#CloseEvalPopup(): bool
  var id = s_state.eval_popup
  if id > 0 && !empty(popup_getpos(id))
    popup_close(id)
  endif
  s_state.eval_popup = 0
  return true
enddef

# Hover/balloon results are deliberately independent from the interactive REPL
# eval popup: a late hover response must never close or overwrite an explicit
# :Vim9DebugEval popup.
legacy def vim9debug#ui#HoverPopup(lines: list<string>): number
  vim9debug#ui#CloseHoverPopup()
  var config: dict<any> = {
    wrap: false,
    filtermode: 'n',
    maxwidth: 80,
    maxheight: 12,
    minwidth: 1,
    minheight: 1,
    border: [],
    padding: [0, 1, 0, 1],
    mapping: false,
    highlight: 'Vim9DebugEvalPopup',
  }
  if &ambiwidth ==# 'single' && &encoding ==# 'utf-8'
    config.borderchars = ['─', '│', '─', '│', '╭', '╮', '╛', '╰']
  endif
  var id = -1
  try
    id = popup_beval(lines, config)
  catch
    id = -1
  endtry
  if id <= 0
    try
      id = popup_atcursor(lines, config)
    catch
      id = 0
    endtry
  endif
  s_state.hover_popup = id
  vim9debug#ui#SyncGlobals()
  return id
enddef

legacy def vim9debug#ui#HoverPopupId(): number
  return s_state.hover_popup
enddef

legacy def vim9debug#ui#CloseHoverPopup(): bool
  var id = get(s_state, 'hover_popup', 0)
  if id > 0 && !empty(popup_getpos(id))
    popup_close(id)
  endif
  s_state.hover_popup = 0
  return true
enddef

# ------------------------------------------------------------------- globals

legacy def vim9debug#ui#SyncGlobals(): void
  g:vim9debug_session_windows = {
    mode: s_state.mode,
    tabpage: s_state.tabnr,
    code: get(s_state.windows, 'code', 0),
    stack_trace: get(s_state.windows, 'stack_trace', 0),
    variables: get(s_state.windows, 'variables', 0),
    watches: get(s_state.windows, 'watches', 0),
    output: get(s_state.windows, 'output', 0),
    eval: s_state.eval_popup,
    hover: get(s_state, 'hover_popup', 0),
    breakpoints: s_state.breakpoints_win,
  }
enddef

legacy def vim9debug#ui#SetBreakpointsWindow(winid: number): void
  s_state.breakpoints_win = winid
  vim9debug#ui#SyncGlobals()
enddef

legacy def vim9debug#ui#BreakpointsWindow(): number
  return s_state.breakpoints_win
enddef

# -------------------------------------------------------------------- cleanup

def Teardown(close_tab: bool): void
  vim9debug#ui#CloseEvalPopup()
  vim9debug#ui#CloseHoverPopup()
  # Capture the breakpoints buffer before the views forget their state.
  var bp_buf = vim9debug#breakpoints#Buffer()
  vim9debug#variables#Stop()
  vim9debug#breakpoints#Stop()
  vim9debug#output#Stop()
  vim9debug#stack_trace#Stop()
  vim9debug#code#Stop()
  vim9debug#signs#Clear()
  RemoveAutocmds()
  silent! nunmenu WinBar

  var tab = s_state.tabnr
  if close_tab && tab > 0 && tab <= tabpagenr('$') && tabpagenr('$') > 1
    execute 'silent! tabclose ' .. tab
  endif

  var buffers: list<number> = []
  for [name, buf] in items(s_state.buffers)
    if buf > 0 && bufexists(buf)
      buffers->add(buf)
    endif
  endfor
  for buf in buffers
    execute 'silent! bwipeout! ' .. buf
  endfor

  # Breakpoints window buffer lives outside s_state.buffers.
  if bp_buf > 0 && bufexists(bp_buf)
    execute 'silent! bwipeout! ' .. bp_buf
  endif

  if exists('g:vim9debug_session_windows')
    unlet g:vim9debug_session_windows
  endif

  s_state.active = false
  s_state.tabnr = -1
  s_state.mode = ''
  s_state.windows = {}
  s_state.buffers = {}
  s_state.winbar_buttons = {}
  s_state.eval_popup = 0
  s_state.hover_popup = 0
  s_state.breakpoints_win = 0
enddef

legacy def vim9debug#ui#Close(): bool
  var was_active = s_state.active
  Teardown(true)
  if was_active
    execute 'doautocmd <nomodeline> User Vim9DebugUIDestroyed'
  endif
  return true
enddef
