vim9script
# vim9debug: Variables and Watches views.
#
# Two of the five main windows: the "Variables" scope tree and the "Watches"
# list. Both keep a hidden nofile buffer (the watches buffer is a prompt buffer,
# exactly like the original) and both get a WinBar:
#
#   Variables : Set | Dump
#   Watches   : Add | Delete | +/- | Set | Dump
#
# The balloon (hover) evaluation expression is installed here as well, mirroring
# the original `enable_auto_hover` behaviour.

var s_vars_buf = 0
var s_watch_buf = 0
var s_vars_win = 0
var s_watch_win = 0
var s_old_options: dict<any> = {}
var s_balloon_installed = false

const VARIABLES_BUTTONS: list<list<string>> = [
  ['Set', 'vim9debug#SetVariableValue()'],
  ['Dump', 'vim9debug#ReadMemory()'],
]

const WATCHES_BUTTONS: list<list<string>> = [
  ['Add', 'vim9debug#AddWatch()'],
  ['Delete', 'vim9debug#DeleteWatch()'],
  ['+/-', 'vim9debug#ExpandVariable()'],
  ['Set', 'vim9debug#SetVariableValue()'],
  ['Dump', 'vim9debug#ReadMemory()'],
]

def SetupMappings(buf: number): void
  var mappings = vim9debug#settings#Mappings('variables')
  var expand = get(mappings, 'expand_collapse', ['<CR>'])
  for key in expand
    execute 'nnoremap <silent> <buffer=' .. buf .. '> ' .. key
      .. ' <Cmd>call vim9debug#ExpandVariable()<CR>'
  endfor
  var del = get(mappings, 'delete', ['<Del>'])
  for key in del
    execute 'nnoremap <silent> <buffer=' .. buf .. '> ' .. key
      .. ' <Cmd>call vim9debug#DeleteWatch()<CR>'
  endfor
enddef

def InstallBalloon(): void
  if !vim9debug#settings#Bool('enable_auto_hover', true)
    return
  endif
  if !has('balloon_eval') && !has('balloon_eval_term')
    return
  endif
  s_old_options = {
    balloonexpr: &balloonexpr,
    ballooneval: &ballooneval,
    balloonevalterm: &balloonevalterm,
  }
  &balloonexpr = 'vim9debug#variables#HoverEvalTooltip()'
  if has('balloon_eval')
    set ballooneval
  endif
  if has('balloon_eval_term')
    set balloonevalterm
  endif
  s_balloon_installed = true
enddef

legacy def vim9debug#variables#Start(sid: number, vars_win: number, watch_win: number): bool
  s_vars_win = vars_win
  s_watch_win = watch_win

  s_vars_buf = vim9debug#ui#ScratchBuffer(vim9debug#ui#BufferName('Variables'))
  s_watch_buf = vim9debug#ui#ScratchBuffer(vim9debug#ui#BufferName('Watches'))

  if s_vars_buf > 0
    vim9debug#ui#ShowBuffer(vars_win, s_vars_buf)
    vim9debug#ui#SetWinFix(vars_win, 'winfixheight')
    SetupMappings(s_vars_buf)
  endif

  if s_watch_buf > 0
    # The watches window is a prompt buffer: "Expression: " + <CR> adds a watch.
    setbufvar(s_watch_buf, '&buftype', 'prompt')
    try
      prompt_setprompt(s_watch_buf, 'Expression: ')
      prompt_setcallback(s_watch_buf, function('vim9debug#variables#AddWatchPrompt'))
    catch
      setbufvar(s_watch_buf, '&buftype', 'nofile')
      vim9debug#ui#Message('watch prompt buffer unavailable: ' .. v:exception, true)
    endtry
    vim9debug#ui#ShowBuffer(watch_win, s_watch_buf)
    vim9debug#ui#SetWinFix(watch_win, 'winfixheight')
    SetupMappings(s_watch_buf)
  endif

  vim9debug#ui#SetButtons('variables', VARIABLES_BUTTONS)
  vim9debug#ui#SetButtons('watches', WATCHES_BUTTONS)

  InstallBalloon()
  return s_vars_buf > 0 && s_watch_buf > 0
enddef

legacy def vim9debug#variables#Stop(): void
  if s_balloon_installed
    if has_key(s_old_options, 'balloonexpr')
      &balloonexpr = s_old_options.balloonexpr
    endif
    if has_key(s_old_options, 'ballooneval')
      &ballooneval = s_old_options.ballooneval
      if has('balloon_eval_term')
        &balloonevalterm = get(s_old_options, 'balloonevalterm', 0)
      endif
    endif
    s_balloon_installed = false
  endif
  s_vars_buf = 0
  s_watch_buf = 0
  s_vars_win = 0
  s_watch_win = 0
  s_old_options = {}
enddef

legacy def vim9debug#variables#Buffer(kind: string = 'variables'): number
  return kind ==# 'watches' ? s_watch_buf : s_vars_buf
enddef

legacy def vim9debug#variables#Window(kind: string = 'variables'): number
  return kind ==# 'watches' ? s_watch_win : s_vars_win
enddef

legacy def vim9debug#variables#BalloonInstalled(): bool
  return s_balloon_installed
enddef

# Replace the buffer contents of a view.
legacy def vim9debug#variables#Render(kind: string, lines: list<string>): bool
  var buf = vim9debug#variables#Buffer(kind)
  if buf <= 0 || !bufexists(buf)
    return false
  endif
  setbufvar(buf, '&modifiable', true)
  deletebufline(buf, 1, '$')
  setbufline(buf, 1, lines)
  setbufvar(buf, '&modifiable', false)
  return true
enddef

legacy def vim9debug#variables#Append(kind: string, lines: list<string>): bool
  var buf = vim9debug#variables#Buffer(kind)
  if buf <= 0 || !bufexists(buf)
    return false
  endif
  setbufvar(buf, '&modifiable', true)
  appendbufline(buf, '$', lines)
  setbufvar(buf, '&modifiable', false)
  return true
enddef

legacy def vim9debug#variables#Contents(kind: string = 'variables'): list<string>
  var buf = vim9debug#variables#Buffer(kind)
  if buf <= 0 || !bufexists(buf)
    return []
  endif
  return getbufline(buf, 1, '$')
enddef

# Prompt buffer callback: <CR> on the "Expression: " line.
legacy def vim9debug#variables#AddWatchPrompt(buf: number, text: string): void
  var expr = trim(text)
  if expr == ''
    return
  endif
  vim9debug#AddWatch(expr)
enddef

# balloonexpr: hover evaluation. The actual evaluation is provided by the DAP
# layer; without a session the balloon stays closed.
legacy def vim9debug#variables#HoverEvalTooltip(): list<string>
  if exists('*vim9debug#dap#HoverEvaluate')
    return call('vim9debug#dap#HoverEvaluate', [v:beval_winnr, v:beval_bufnr,
                                                v:beval_lnum, v:beval_text])
  endif
  return []
enddef

# ------------------------------------------------------- DAP variables model
#
# The Variables window shows the scopes of the selected stack frame and their
# values, i.e. the tree the DAP `scopes`/`variables` requests return. Scopes
# start expanded; a value with a variablesReference is marked with "+" and is
# expanded by :Vim9DebugExpandVariable (or <CR>), which asks the session for
# the children and re-renders the tree in place.

var s_scopes: list<dict<any>> = []
var s_children: dict<any> = {}
var s_expanded: dict<bool> = {}
var s_nodes: list<dict<any>> = []
var s_rendered: list<string> = []
var s_watch_exprs: list<string> = []
var s_watch_results: dict<any> = {}
var s_watch_children: dict<any> = {}
var s_watch_expanded: dict<bool> = {}
var s_watch_nodes: list<dict<any>> = []
var s_watch_rendered: list<string> = []

legacy def vim9debug#variables#SetScopes(scopes: list<dict<any>>): void
  s_scopes = deepcopy(scopes)
  s_children = {}
  s_expanded = {}
  s_nodes = []
  s_rendered = []
  for index in range(len(s_scopes))
    s_expanded[ScopeKey(s_scopes[index], index)] = true
  endfor
enddef

# Children of a scope are cached under its variablesReference so that
# setVariable/variables refreshes address the same key as the tree node.
def ScopeKey(scope: dict<any>, index: number): string
  var reference = str2nr(vim9debug#dap#Str(get(scope, 'variablesReference', 0)))
  return reference > 0 ? vim9debug#dap#Str(reference) : 'scope:' .. index
enddef

legacy def vim9debug#variables#Scopes(): list<dict<any>>
  return deepcopy(s_scopes)
enddef

# Drop the tree but keep the user's watch expressions (they survive a session).
legacy def vim9debug#variables#Reset(): void
  s_scopes = []
  s_children = {}
  s_expanded = {}
  s_nodes = []
  s_rendered = []
  s_watch_results = {}
enddef

legacy def vim9debug#variables#SetChildren(key: any, variables: list<dict<any>>): void
  s_children[vim9debug#dap#Str(key)] = deepcopy(variables)
enddef

legacy def vim9debug#variables#Children(key: any): list<dict<any>>
  return deepcopy(get(s_children, vim9debug#dap#Str(key), []))
enddef

legacy def vim9debug#variables#HasChildren(key: any): bool
  return has_key(s_children, vim9debug#dap#Str(key))
enddef

legacy def vim9debug#variables#IsExpanded(key: any): bool
  return get(s_expanded, vim9debug#dap#Str(key), false)
enddef

legacy def vim9debug#variables#SetExpanded(key: any, expanded: bool): void
  s_expanded[vim9debug#dap#Str(key)] = expanded
enddef

# One rendered line of a variable, e.g. "  +arr (list) = [1, 2]".
legacy def vim9debug#variables#FormatVariable(variable: dict<any>, indent: number = 1, expanded: bool = false): string
  var name = vim9debug#dap#Str(get(variable, 'name', '?'))
  var type_name = vim9debug#dap#Str(get(variable, 'type', ''))
  var value = vim9debug#dap#Str(get(variable, 'value', ''))
  var reference = str2nr(vim9debug#dap#Str(get(variable, 'variablesReference', 0)))
  var marker = '  '
  if reference > 0
    marker = expanded ? '- ' : '+ '
  endif
  var line = repeat('  ', indent) .. marker .. name
  if type_name != ''
    line ..= ' (' .. type_name .. ')'
  endif
  if value != ''
    line ..= ' = ' .. value
  endif
  return line
enddef

legacy def vim9debug#variables#FormatScope(scope: dict<any>): string
  var name = vim9debug#dap#Str(get(scope, 'name', 'Scope'))
  var expensive = false
  if get(scope, 'expensive', false)
    expensive = true
  endif
  return expensive ? name .. ' (expensive)' : name
enddef

def Flatten(variables: list<dict<any>>, indent: number, parent: number, lines: list<string>, nodes: list<dict<any>>): void
  for variable in variables
    var reference = str2nr(vim9debug#dap#Str(get(variable, 'variablesReference', 0)))
    var key = reference > 0 ? vim9debug#dap#Str(reference) : ''
    var expanded = false
    if reference > 0
      expanded = get(s_expanded, key, false)
    endif
    lines->add(vim9debug#variables#FormatVariable(variable, indent, expanded))
    nodes->add({
      kind: 'variable',
      tree: 'variables',
      name: vim9debug#dap#Str(get(variable, 'name', '')),
      value: vim9debug#dap#Str(get(variable, 'value', '')),
      type: vim9debug#dap#Str(get(variable, 'type', '')),
      ref: reference,
      key: key,
      parent: parent,
      memory: vim9debug#dap#Str(get(variable, 'memoryReference', '')),
      evaluate: vim9debug#dap#Str(get(variable, 'evaluateName', '')),
      indent: indent,
      lnum: 0,
    })
    if reference > 0 && expanded && has_key(s_children, key)
      Flatten(get(s_children, key, []), indent + 1, reference, lines, nodes)
    endif
  endfor
enddef

legacy def vim9debug#variables#RenderTree(): bool
  var lines: list<string> = []
  var nodes: list<dict<any>> = []
  var index = 0
  for scope in s_scopes
    var key = ScopeKey(scope, index)
    var reference = str2nr(vim9debug#dap#Str(get(scope, 'variablesReference', 0)))
    lines->add(vim9debug#variables#FormatScope(scope))
    nodes->add({
      kind: 'scope',
      tree: 'variables',
      index: index,
      key: key,
      name: vim9debug#dap#Str(get(scope, 'name', '')),
      ref: reference,
      parent: 0,
      indent: 0,
      lnum: 0,
    })
    if get(s_expanded, key, true)
      Flatten(get(s_children, key, []), 1, reference, lines, nodes)
    endif
    index += 1
  endfor
  if empty(lines)
    lines->add('No variables (no stopped frame)')
    nodes->add({kind: 'info', key: '', ref: 0, parent: 0, lnum: 0, indent: 0})
  endif
  var lnum = 1
  for node in nodes
    node.lnum = lnum
    lnum += 1
  endfor
  s_nodes = nodes
  s_rendered = lines
  return vim9debug#variables#Render('variables', lines)
enddef

legacy def vim9debug#variables#Lines(): list<string>
  return copy(s_rendered)
enddef

legacy def vim9debug#variables#Nodes(): list<dict<any>>
  return deepcopy(s_nodes)
enddef

legacy def vim9debug#variables#NodeAt(lnum: number): dict<any>
  if lnum <= 0 || lnum > len(s_nodes)
    return {}
  endif
  return deepcopy(s_nodes[lnum - 1])
enddef

legacy def vim9debug#variables#NodeAtCursor(): dict<any>
  var current = bufnr('%')
  var vars_buf = vim9debug#variables#Buffer('variables')
  if vars_buf > 0 && bufexists(vars_buf) && current == vars_buf
    return vim9debug#variables#NodeAt(line('.'))
  endif
  var watch_buf = vim9debug#variables#Buffer('watches')
  if watch_buf > 0 && bufexists(watch_buf) && current == watch_buf
    return vim9debug#variables#WatchNodeAt(line('.'))
  endif
  return {}
enddef

# Cached value lookup, used by the balloon (hover) evaluation.
legacy def vim9debug#variables#LookupValue(name: string): string
  for node in s_nodes
    if get(node, 'kind', '') ==# 'variable' && vim9debug#dap#Str(get(node, 'name', '')) ==# name
      return vim9debug#dap#Str(get(node, 'value', ''))
    endif
  endfor
  return ''
enddef

# Apply a setVariable result to the cached children list.
legacy def vim9debug#variables#UpdateVariable(reference: number, name: string, body: dict<any>): bool
  var key = vim9debug#dap#Str(reference)
  if !has_key(s_children, key)
    return false
  endif
  var found = false
  for variable in s_children[key]
    if vim9debug#dap#Str(get(variable, 'name', '')) ==# name
      if has_key(body, 'value')
        variable.value = vim9debug#dap#Str(body.value)
      endif
      if has_key(body, 'type')
        variable.type = vim9debug#dap#Str(body.type)
      endif
      if has_key(body, 'variablesReference')
        variable.variablesReference = str2nr(vim9debug#dap#Str(body.variablesReference))
      endif
      found = true
    endif
  endfor
  return found
enddef

# --------------------------------------------------------------- watch list

legacy def vim9debug#variables#WatchExpressions(): list<string>
  return copy(s_watch_exprs)
enddef

legacy def vim9debug#variables#SetWatchExpressions(expressions: list<string>): void
  s_watch_exprs = copy(expressions)
  for expression in keys(s_watch_results)
    if index(s_watch_exprs, expression) < 0
      remove(s_watch_results, expression)
    endif
  endfor
enddef

legacy def vim9debug#variables#AddWatchExpression(expression: string): bool
  if index(s_watch_exprs, expression) < 0
    s_watch_exprs->add(expression)
  endif
  return true
enddef

legacy def vim9debug#variables#RemoveWatchExpression(expression: string): bool
  var index_value = index(s_watch_exprs, expression)
  if index_value < 0
    return false
  endif
  remove(s_watch_exprs, index_value)
  if has_key(s_watch_results, expression)
    remove(s_watch_results, expression)
  endif
  var root_key = 'watch:' .. expression
  if has_key(s_watch_expanded, root_key)
    remove(s_watch_expanded, root_key)
  endif
  # Child expansion keys do not carry their owner expression.  They are cheap
  # UI state and are dropped with any deletion so a removed tree can never
  # resurrect collapsed/expanded state when the same expression is added again.
  for key in keys(s_watch_expanded)
    if strpart(key, 0, 9) ==# 'watchref:'
      remove(s_watch_expanded, key)
    endif
  endfor
  return true
enddef

legacy def vim9debug#variables#SetWatchResult(expression: string, body: dict<any>): void
  s_watch_results[expression] = {
    value: vim9debug#dap#Str(get(body, 'result', get(body, 'value', ''))),
    type: vim9debug#dap#Str(get(body, 'type', '')),
    variablesReference: str2nr(vim9debug#dap#Str(get(body, 'variablesReference', 0))),
  }
enddef

legacy def vim9debug#variables#SetWatchError(expression: string, message: string): void
  s_watch_results[expression] = {error: message}
enddef

legacy def vim9debug#variables#WatchResult(expression: string): dict<any>
  return deepcopy(get(s_watch_results, expression, {}))
enddef

legacy def vim9debug#variables#ClearWatchResults(): void
  s_watch_results = {}
enddef

legacy def vim9debug#variables#FormatWatch(expression: string): string
  var result: dict<any> = get(s_watch_results, expression, {})
  if empty(result)
    return expression .. ' = <not evaluated>'
  endif
  if has_key(result, 'error')
    return expression .. ' = <error: ' .. vim9debug#dap#Str(result.error) .. '>'
  endif
  var line = expression .. ' = ' .. vim9debug#dap#Str(get(result, 'value', ''))
  var type_name = vim9debug#dap#Str(get(result, 'type', ''))
  if type_name != ''
    line ..= ' (' .. type_name .. ')'
  endif
  return line
enddef

# Append a raw expression line above the prompt (used without a session).
legacy def vim9debug#variables#AddWatchLine(expression: string): bool
  var buf = vim9debug#variables#Buffer('watches')
  if buf <= 0 || !bufexists(buf)
    return false
  endif
  var lines = getbufline(buf, 1, '$')
  var at = len(lines)
  if getbufvar(buf, '&buftype') ==# 'prompt'
    at = max([len(lines) - 1, 0])
  endif
  setbufvar(buf, '&modifiable', true)
  appendbufline(buf, at, expression)
  setbufvar(buf, '&modifiable', false)
  return true
enddef

# ---------------------------------------------------------- watch tree model

legacy def vim9debug#variables#SetWatchChildren(reference: any, variables: list<dict<any>>): void
  s_watch_children[vim9debug#dap#Str(reference)] = deepcopy(variables)
enddef

legacy def vim9debug#variables#WatchChildren(reference: any): list<dict<any>>
  return deepcopy(get(s_watch_children, vim9debug#dap#Str(reference), []))
enddef

legacy def vim9debug#variables#HasWatchChildren(reference: any): bool
  return has_key(s_watch_children, vim9debug#dap#Str(reference))
enddef

legacy def vim9debug#variables#IsWatchExpanded(key: any): bool
  return get(s_watch_expanded, vim9debug#dap#Str(key), false)
enddef

legacy def vim9debug#variables#SetWatchExpanded(key: any, expanded: bool): void
  s_watch_expanded[vim9debug#dap#Str(key)] = expanded
enddef

def FlattenWatchVariables(variables: list<dict<any>>, indent: number, parent: number, lines: list<string>, nodes: list<dict<any>>): void
  for variable in variables
    var reference = str2nr(vim9debug#dap#Str(get(variable, 'variablesReference', 0)))
    var key = reference > 0 ? 'watchref:' .. vim9debug#dap#Str(reference) : ''
    var expanded = reference > 0 && get(s_watch_expanded, key, false)
    lines->add(vim9debug#variables#FormatVariable(variable, indent, expanded))
    nodes->add({
      kind: 'variable',
      tree: 'watches',
      name: vim9debug#dap#Str(get(variable, 'name', '')),
      value: vim9debug#dap#Str(get(variable, 'value', '')),
      type: vim9debug#dap#Str(get(variable, 'type', '')),
      ref: reference,
      key: key,
      parent: parent,
      memory: vim9debug#dap#Str(get(variable, 'memoryReference', '')),
      evaluate: vim9debug#dap#Str(get(variable, 'evaluateName', '')),
      indent: indent,
      lnum: 0,
    })
    if reference > 0 && expanded && has_key(s_watch_children, vim9debug#dap#Str(reference))
      FlattenWatchVariables(get(s_watch_children, vim9debug#dap#Str(reference), []),
        indent + 1, reference, lines, nodes)
    endif
  endfor
enddef

def WatchRootLine(expression: string): string
  var result: dict<any> = get(s_watch_results, expression, {})
  var reference = str2nr(vim9debug#dap#Str(get(result, 'variablesReference', 0)))
  var key = 'watch:' .. expression
  var marker = ''
  if reference > 0
    marker = get(s_watch_expanded, key, false) ? '- ' : '+ '
  endif
  if empty(result)
    return marker .. expression
  endif
  if has_key(result, 'error')
    return marker .. expression .. ' = <error: ' .. vim9debug#dap#Str(result.error) .. '>'
  endif
  var line = marker .. expression .. ' = ' .. vim9debug#dap#Str(get(result, 'value', ''))
  var type_name = vim9debug#dap#Str(get(result, 'type', ''))
  if type_name != ''
    line ..= ' (' .. type_name .. ')'
  endif
  return line
enddef

# Repaint the Watches window: root expressions, their expandable value trees,
# plus the prompt line, which must stay the last line of a prompt buffer.
legacy def vim9debug#variables#RenderWatches(): bool
  var buf = vim9debug#variables#Buffer('watches')
  if buf <= 0 || !bufexists(buf)
    return false
  endif
  var lines: list<string> = []
  var nodes: list<dict<any>> = []
  for expression in s_watch_exprs
    var result: dict<any> = get(s_watch_results, expression, {})
    var reference = str2nr(vim9debug#dap#Str(get(result, 'variablesReference', 0)))
    var key = 'watch:' .. expression
    lines->add(WatchRootLine(expression))
    nodes->add({
      kind: 'watch',
      tree: 'watches',
      expression: expression,
      name: expression,
      value: vim9debug#dap#Str(get(result, 'value', '')),
      type: vim9debug#dap#Str(get(result, 'type', '')),
      ref: reference,
      key: key,
      parent: 0,
      memory: vim9debug#dap#Str(get(result, 'memoryReference', '')),
      indent: 0,
      lnum: 0,
    })
    if reference > 0 && get(s_watch_expanded, key, false)
      FlattenWatchVariables(get(s_watch_children, vim9debug#dap#Str(reference), []),
        1, reference, lines, nodes)
    endif
  endfor
  lines->add('Expression: ')
  nodes->add({kind: 'prompt', tree: 'watches', key: '', ref: 0, parent: 0,
    indent: 0, lnum: 0})

  var lnum = 1
  for node in nodes
    node.lnum = lnum
    lnum += 1
  endfor
  s_watch_nodes = nodes
  s_watch_rendered = copy(lines)

  var is_prompt = getbufvar(buf, '&buftype') ==# 'prompt'
  if is_prompt
    setbufvar(buf, '&buftype', 'nofile')
  endif
  setbufvar(buf, '&modifiable', true)
  silent! deletebufline(buf, 1, '$')
  setbufline(buf, 1, lines)
  setbufvar(buf, '&modifiable', false)
  if is_prompt
    setbufvar(buf, '&buftype', 'prompt')
    try
      prompt_setprompt(buf, 'Expression: ')
      prompt_setcallback(buf, function('vim9debug#variables#AddWatchPrompt'))
    catch
      # A non-prompt Vim build: the buffer still lists the watches.
    endtry
  endif
  return true
enddef

legacy def vim9debug#variables#WatchNodes(): list<dict<any>>
  return deepcopy(s_watch_nodes)
enddef

legacy def vim9debug#variables#WatchNodeAt(lnum: number): dict<any>
  if lnum <= 0 || lnum > len(s_watch_nodes)
    return {}
  endif
  return deepcopy(s_watch_nodes[lnum - 1])
enddef
