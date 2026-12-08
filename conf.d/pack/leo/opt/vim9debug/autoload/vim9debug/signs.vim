vim9script
# vim9debug: signs.
#
# Mirrors the sign set of the original vimspector (PC / PCBP / NonActivePC and
# BP / BPCond / BPLog / BPDisabled / CurrentThread / CurrentFrame) using the
# Vim 9 sign_* functions instead of :sign commands.

const PC_GROUP = 'Vim9DebugCode'
const BP_GROUP = 'Vim9DebugBP'

# name -> [text, double-width text, highlight, line highlight]
const SIGNS: dict<any> = {
  vim9debugPC: ['▶', '▶', 'MatchParen', 'CursorLine'],
  vim9debugPCBP: ['●▶', '▷', 'MatchParen', 'CursorLine'],
  vim9debugNonActivePC: ['', '', '', 'DiffAdd'],
  vim9debugBP: ['●', '●', 'Vim9DebugBPSign', ''],
  vim9debugBPCond: ['◆', '◆', 'Vim9DebugBPCondSign', ''],
  vim9debugBPLog: ['▶', '▶', 'Vim9DebugBPLogSign', ''],
  vim9debugBPDisabled: ['○', '○', 'Vim9DebugBPDisabledSign', ''],
  vim9debugCurrentThread: ['▶', '▶', 'Vim9DebugCurrentThread', ''],
  vim9debugCurrentFrame: ['▶', '▶', 'Vim9DebugCurrentFrame', ''],
}

var s_defined: dict<bool> = {}

# Highlight groups; only set defaults so a colorscheme may override them.
def DefineHighlights(): void
  highlight default Vim9DebugPCSign ctermfg=214 guifg=#ffaf00
  highlight default Vim9DebugBPSign ctermfg=196 guifg=#ff0000
  highlight default Vim9DebugBPCondSign ctermfg=220 guifg=#ffd700
  highlight default Vim9DebugBPLogSign ctermfg=39 guifg=#00afff
  highlight default Vim9DebugBPDisabledSign ctermfg=244 guifg=#808080
  highlight default Vim9DebugCurrentThread ctermfg=39 guifg=#00afff
  highlight default Vim9DebugCurrentFrame ctermfg=214 guifg=#ffaf00
  highlight default Vim9DebugBalloonBorder ctermfg=244 guifg=#808080
  highlight default link Vim9DebugLocation NonText
  highlight default link Vim9DebugValue Identifier
  highlight default link Vim9DebugVariable Identifier
  highlight default link Vim9DebugScope Title
enddef

def DefineOne(name: string): bool
  if get(s_defined, name, false) && !empty(sign_getdefined(name))
    return true
  endif
  var spec = get(SIGNS, name, [])
  if empty(spec)
    return false
  endif
  var text: string = &ambiwidth ==# 'double' ? spec[1] : spec[0]
  var attrs: dict<any> = {}
  if text != ''
    # Right-align 1-cell signs the same way the original does.
    attrs.text = strdisplaywidth(text) < 2 && text != '▶' ? ' ' .. text : text
  endif
  if spec[2] != ''
    attrs.texthl = spec[2]
  endif
  if spec[3] != ''
    attrs.linehl = spec[3]
  endif
  var ok = sign_define(name, attrs)
  s_defined[name] = ok != -1
  return ok != -1
enddef

legacy def vim9debug#signs#Names(): list<string>
  return keys(SIGNS)->sort()
enddef

legacy def vim9debug#signs#Group(kind: string): string
  return kind ==# 'breakpoint' ? BP_GROUP : PC_GROUP
enddef

legacy def vim9debug#signs#Define(): bool
  DefineHighlights()
  var ok = true
  for name in keys(SIGNS)
    ok = DefineOne(name) && ok
  endfor
  return ok
enddef

legacy def vim9debug#signs#ProgramCounterSigns(): bool
  DefineHighlights()
  return DefineOne('vim9debugPC')
    && DefineOne('vim9debugPCBP')
    && DefineOne('vim9debugNonActivePC')
enddef

legacy def vim9debug#signs#BreakpointSigns(): bool
  DefineHighlights()
  return DefineOne('vim9debugBP')
    && DefineOne('vim9debugBPCond')
    && DefineOne('vim9debugBPLog')
    && DefineOne('vim9debugBPDisabled')
enddef

legacy def vim9debug#signs#Defined(name: string): bool
  return !empty(sign_getdefined(name))
enddef

# Resolve a buffer number or file name to a buffer that can carry signs.
# `bufadd()` creates an unlisted buffer for files that are not open yet, which
# is exactly what :sign place does for a file name.
def ResolveBuffer(target: any): number
  if type(target) == v:t_number
    return target
  endif
  var name = type(target) == v:t_string ? target : string(target)
  var buf = bufnr(name, false)
  if buf > 0
    return buf
  endif
  if filereadable(name)
    return bufadd(name)
  endif
  return 0
enddef

# Place a sign. Returns the sign id or 0 on failure.
legacy def vim9debug#signs#Place(id: number, group: string, name: string, target: any, line: number): number
  if !vim9debug#signs#Defined(name)
    DefineOne(name)
  endif
  var buf = ResolveBuffer(target)
  if buf <= 0
    return 0
  endif
  var prio = vim9debug#settings#SignPriority(name)
  var placed = sign_place(id, group, name, buf, { lnum: line, priority: prio })
  return placed
enddef

legacy def vim9debug#signs#PlaceBreakpoint(id: number, file: string, line: number, kind: string = 'vim9debugBP'): number
  return vim9debug#signs#Place(id, BP_GROUP, kind, file, line)
enddef

legacy def vim9debug#signs#Unplace(id: number, group: string): bool
  if id <= 0
    return true
  endif
  return sign_unplace(group, { id: id }) == 0
enddef

legacy def vim9debug#signs#UnplaceAll(group: string): bool
  return sign_unplace(group) == 0
enddef

# Signs currently placed in a group (optionally limited to one file).
legacy def vim9debug#signs#List(group: string, file: string = ''): list<dict<any>>
  var target = file == '' ? '%' : file
  var places = sign_getplaced(target, { group: group })
  if empty(places)
    return []
  endif
  return places[0].signs
enddef

legacy def vim9debug#signs#Count(group: string, file: string = ''): number
  return len(vim9debug#signs#List(group, file))
enddef

legacy def vim9debug#signs#Clear(): void
  vim9debug#signs#UnplaceAll(PC_GROUP)
  vim9debug#signs#UnplaceAll(BP_GROUP)
enddef

legacy def vim9debug#signs#Groups(): list<string>
  return [PC_GROUP, BP_GROUP]
enddef
