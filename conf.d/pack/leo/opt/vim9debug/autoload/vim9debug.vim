vim9script
# vim9debug: public entry points.
#
# Every command (Vim9Debug*) maps onto a function with the required
# `vim9debug#` prefix. The UI shell lives in autoload/vim9debug/ui.vim; the
# debug adapter (DAP) engine, the installer and the template engine are separate
# deliveries, so calls into them are resolved dynamically through #Dispatch()
# and degrade to a clear message when they are not loaded yet.

const VERSION = '0.1.0-ui'
const SESSION_MODULES = ['vim9debug#dap#', 'vim9debug#session#',
                         'vim9debug#installer#', 'vim9debug#config#']

def Find(name: string): string
  for prefix in SESSION_MODULES
    var candidate = prefix .. name
    if exists('*' .. candidate)
      return candidate
    endif
  endfor
  return ''
enddef

# Resolve a function of a later delivery stage, or report that it is missing.
legacy def vim9debug#Dispatch(name: string, args: list<any> = []): any
  var fn = Find(name)
  if fn == ''
    vim9debug#ui#Message(name .. ' requires the debug adapter layer (not part of this UI delivery)')
    return null
  endif
  return call(fn, args)
enddef

# Expression completion for :Vim9DebugEval / :Vim9DebugWatch.
legacy def vim9debug#CompleteExpr(lead: string, cmdline: string, cursorpos: number): list<string>
  try
    return getcompletion(lead, 'var')
  catch
    return []
  endtry
enddef

legacy def vim9debug#Version(): string
  return VERSION
enddef

legacy def vim9debug#IsActive(): bool
  return vim9debug#ui#IsActive()
enddef

# ---------------------------------------------------------------- workspace

legacy def vim9debug#Start(mode: string = ''): number
  var sid = vim9debug#ui#Start(mode)
  var active_mode = vim9debug#ui#Mode()
  vim9debug#output#Append('Console',
    ['[vim9debug ' .. VERSION .. '] workspace ready (mode: ' .. active_mode .. ')'])

  # The start command is the debugging entry point, not merely a window
  # layout command: when a project configuration is present, resolve it and
  # launch its adapter.  Without a configuration file the workspace remains
  # available for a manual vim9debug#dap#Start() call.
  try
    var config_path = vim9debug#config#Find()
    if config_path != '' && !vim9debug#session#IsActive()
      vim9debug#output#Append('Console', ['[config] ' .. config_path])
      vim9debug#config#Start(config_path)
    endif
  catch
    vim9debug#ui#Message('failed to start from the configuration: ' .. v:exception, true)
  endtry

  vim9debug#ui#Focus('code')
  return sid
enddef

legacy def vim9debug#Reset(): bool
  var was_active = vim9debug#ui#IsActive()
  # Reset owns the whole workspace lifecycle.  In particular it must not
  # leave an adapter job or TCP server running after the windows disappear.
  try
    if vim9debug#session#IsActive() || vim9debug#session#HasTransport()
      vim9debug#session#Stop()
    endif
  catch
  endtry
  vim9debug#breakpoints#Stop()
  vim9debug#output#Stop()
  vim9debug#stack_trace#Stop()
  vim9debug#code#Stop()
  vim9debug#ui#Close()
  if was_active
    vim9debug#ui#Message('workspace closed')
  endif
  return true
enddef

legacy def vim9debug#DebugInfo(): dict<any>
  var windows = vim9debug#ui#Windows()
  var info: dict<any> = {
    version: VERSION,
    active: vim9debug#ui#IsActive(),
    session_id: vim9debug#ui#SessionId(),
    mode: vim9debug#ui#Mode(),
    tabpage: vim9debug#ui#TabNr(),
    windows: windows,
    pc_signs: vim9debug#signs#Count('Vim9DebugCode'),
    bp_signs: vim9debug#signs#Count('Vim9DebugBP'),
    breakpoints: len(vim9debug#breakpoints#Items()),
    output: vim9debug#output#Active(),
  }
  vim9debug#ui#Message(string(info))
  return info
enddef

# ---------------------------------------------------------------- windows

legacy def vim9debug#Focus(name: string): bool
  return vim9debug#ui#Focus(name)
enddef

legacy def vim9debug#Breakpoints(): bool
  if !vim9debug#ui#IsActive()
    vim9debug#ui#Start()
  endif
  vim9debug#breakpoints#Start(vim9debug#ui#SessionId(), true)
  return vim9debug#ui#BreakpointsWindow() > 0
enddef

legacy def vim9debug#ShowOutput(category: string = ''): bool
  if !vim9debug#ui#IsActive()
    vim9debug#ui#Start()
  endif
  vim9debug#ui#Focus('output')
  return vim9debug#output#Show(category)
enddef

legacy def vim9debug#NextOutput(): bool
  return vim9debug#output#Next()
enddef

legacy def vim9debug#ToggleLog(): bool
  return vim9debug#ShowOutput('Vim9Debug')
enddef

legacy def vim9debug#Eval(expression: string = ''): number
  if !vim9debug#ui#IsActive()
    vim9debug#ui#Start()
  endif
  if expression != '' && Find('Evaluate') != ''
    try
      if vim9debug#session#IsActive()
        vim9debug#Dispatch('Evaluate', [expression])
        return vim9debug#ui#EvalPopupId()
      endif
    catch
    endtry
  endif
  var lines: list<string> = []
  if expression != ''
    lines->add('expression: ' .. expression)
  endif
  lines->add('evaluation requires a debug session (DAP layer not loaded)')
  return vim9debug#ui#EvalPopup(lines)
enddef

# ---------------------------------------------------------------- variables

legacy def vim9debug#AddWatch(expression: string = ''): bool
  if !vim9debug#ui#IsActive()
    vim9debug#ui#Start()
  endif
  if expression == ''
    vim9debug#ui#Focus('watches')
    return true
  endif
  if Find('AddWatch') != ''
    return call(Find('AddWatch'), [expression])
  endif
  var buf = vim9debug#variables#Buffer('watches')
  if buf <= 0 || !bufexists(buf)
    return false
  endif
  var lines = getbufline(buf, 1, '$')
  var at = getbufvar(buf, '&buftype') ==# 'prompt' ? max([len(lines) - 1, 0]) : len(lines)
  appendbufline(buf, at, [expression])
  vim9debug#ui#Message('watch added: ' .. expression
    .. ' (evaluation requires the DAP layer)')
  return true
enddef

legacy def vim9debug#DeleteWatch(): bool
  var buf = vim9debug#variables#Buffer('watches')
  if buf <= 0 || bufnr('%') != buf
    vim9debug#ui#Message('place the cursor in the Watches window first')
    return false
  endif
  var node = vim9debug#variables#NodeAtCursor()
  if empty(node) || get(node, 'kind', '') !=# 'watch'
    vim9debug#ui#Message('place the cursor on a watch expression (not the prompt or a child value)')
    return false
  endif
  var expression = vim9debug#dap#Str(get(node, 'expression', get(node, 'name', '')))
  if expression == ''
    return false
  endif
  if !vim9debug#session#RemoveWatch(expression)
    return false
  endif
  vim9debug#ui#Message('watch deleted: ' .. expression)
  return true
enddef

legacy def vim9debug#ExpandVariable(): bool
  if Find('ExpandVariable') != ''
    return call(Find('ExpandVariable'), [])
  endif
  vim9debug#ui#Message('expanding variables requires the DAP layer')
  return false
enddef

legacy def vim9debug#SetVariableValue(): bool
  if Find('SetVariableValue') != ''
    return call(Find('SetVariableValue'), [])
  endif
  vim9debug#ui#Message('setting variable values requires the DAP layer')
  return false
enddef

legacy def vim9debug#ReadMemory(): bool
  if Find('ReadMemory') != ''
    return call(Find('ReadMemory'), [])
  endif
  vim9debug#ui#Message('reading memory requires the DAP layer')
  return false
enddef

# ---------------------------------------------------------------- execution

legacy def vim9debug#Stop(): any
  return vim9debug#Dispatch('Stop')
enddef

legacy def vim9debug#Continue(): any
  return vim9debug#Dispatch('Continue')
enddef

legacy def vim9debug#Pause(): any
  return vim9debug#Dispatch('Pause')
enddef

legacy def vim9debug#StepOver(): any
  return vim9debug#Dispatch('StepOver')
enddef

legacy def vim9debug#StepInto(): any
  return vim9debug#Dispatch('StepInto')
enddef

legacy def vim9debug#StepOut(): any
  return vim9debug#Dispatch('StepOut')
enddef

legacy def vim9debug#Restart(): any
  return vim9debug#Dispatch('Restart')
enddef

legacy def vim9debug#WriteSessionFile(file: string = ''): any
  return vim9debug#Dispatch('WriteSessionFile', [file])
enddef

legacy def vim9debug#ReadSessionFile(file: string = ''): any
  return vim9debug#Dispatch('ReadSessionFile', [file])
enddef
