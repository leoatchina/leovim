vim9script
# vim9debug: Code view.
#
# The fourth main window: the code window keeps the user's real source buffer
# (no scratch buffer). This module owns the code WinBar
# (Stop / Cont / Pause / Next / Step / Out / Restart / Reset) and the program
# counter sign, both taken from the original CodeView.

var s_win = 0
var s_frame: dict<any> = {}
var s_sign_id = 0

const BUTTONS: list<list<string>> = [
  ['■ Stop', 'vim9debug#Stop()'],
  ['▶ Cont', 'vim9debug#Continue()'],
  ['▷ Pause', 'vim9debug#Pause()'],
  ['↷ Next', 'vim9debug#StepOver()'],
  ['→ Step', 'vim9debug#StepInto()'],
  ['← Out', 'vim9debug#StepOut()'],
  ['↺', 'vim9debug#Restart()'],
  ['✕', 'vim9debug#Reset()'],
]

legacy def vim9debug#code#Start(sid: number, win: number): bool
  s_win = win
  s_sign_id = 1000 * sid + 1
  s_frame = {}
  vim9debug#signs#ProgramCounterSigns()
  vim9debug#ui#SetButtons('code', BUTTONS)
  return true
enddef

legacy def vim9debug#code#Stop(): void
  vim9debug#code#ClearPC()
  s_win = 0
  s_frame = {}
enddef

legacy def vim9debug#code#Window(): number
  return s_win
enddef

legacy def vim9debug#code#Buttons(): list<list<string>>
  return deepcopy(BUTTONS)
enddef

legacy def vim9debug#code#Frame(): dict<any>
  return copy(s_frame)
enddef

legacy def vim9debug#code#PCFile(): string
  return get(s_frame, 'file', '')
enddef

legacy def vim9debug#code#PCLine(): number
  return str2nr(string(get(s_frame, 'line', 0)))
enddef

# Normalize a DAP StackFrame (or a plain {file, line}) into our frame dict.
def NormalizeFrame(frame: dict<any>): dict<any>
  var file = get(frame, 'file', '')
  var lnum = get(frame, 'line', 0)
  if file == '' && has_key(frame, 'source')
    var source: any = get(frame, 'source', {})
    if type(source) == v:t_dict
      file = get(source, 'path', get(source, 'name', ''))
    endif
  endif
  if lnum == 0 && has_key(frame, 'line')
    lnum = frame.line
  endif
  var path = file == '' ? '' : fnamemodify(type(file) == v:t_string ? file : string(file), ':p')
  return {
    file: path,
    line: str2nr(string(lnum)),
    id: get(frame, 'id', 0),
    name: get(frame, 'name', ''),
  }
enddef

legacy def vim9debug#code#SetFrame(frame: dict<any>): void
  s_frame = NormalizeFrame(frame)
enddef

legacy def vim9debug#code#ShowPC(frame: dict<any>): bool
  vim9debug#code#ClearPC()
  s_frame = NormalizeFrame(frame)
  var file: string = s_frame.file
  var lnum: number = s_frame.line
  if file == '' || lnum <= 0
    return false
  endif

  # Open the location first, so the sign can be placed in a loaded buffer.
  var win = s_win > 0 ? s_win : win_getid()
  if win_gotoid(win)
    execute 'silent! edit ' .. fnameescape(file)
    execute 'silent! normal! ' .. lnum .. 'G'
  endif

  var placed = vim9debug#signs#Place(s_sign_id, 'Vim9DebugCode', 'vim9debugPC',
                                     bufnr('%'), lnum)
  if placed > 0
    s_sign_id += 1
  endif
  return placed > 0
enddef

legacy def vim9debug#code#ClearPC(): bool
  vim9debug#signs#UnplaceAll('Vim9DebugCode')
  s_frame = {}
  return true
enddef

legacy def vim9debug#code#JumpTo(file: string, line: number): bool
  if file == ''
    return false
  endif
  var win = s_win > 0 ? s_win : win_getid()
  if !win_gotoid(win)
    return false
  endif
  execute 'silent! edit ' .. fnameescape(file)
  execute 'silent! normal! ' .. line .. 'G'
  return true
enddef
