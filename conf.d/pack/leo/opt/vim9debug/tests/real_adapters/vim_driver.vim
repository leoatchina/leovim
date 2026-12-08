vim9script
# Generic Vim-side worker for tests/check_real_adapters.py.
# The Python orchestrator supplies a JSON job and consumes the JSON result.

var job_path = get(g:, 'vim9debug_real_job', '')
var output_path = get(g:, 'vim9debug_real_out', '')
var job: dict<any> = {}
var result: dict<any> = {
  mode: '',
  gadget: '',
  phase: 'boot',
  fatal: '',
  pass: false,
}

def Now(): string
  return strftime('%Y-%m-%dT%H:%M:%S', localtime())
enddef

def Save(): void
  result.updated = Now()
  writefile([json_encode(result)], output_path)
enddef

def Tail(lines: list<any>, count: number): list<string>
  var start = len(lines) > count ? len(lines) - count : 0
  var selected: list<string> = []
  for item in lines[start : ]
    selected->add(vim9debug#dap#Str(item))
  endfor
  return selected
enddef

def AsList(value: any): list<any>
  if type(value) == v:t_list
    return value
  endif
  if type(value) == v:t_string && value != ''
    return [value]
  endif
  return []
enddef


def AsNumber(value: any, fallback: number): number
  if type(value) == v:t_number
    return value
  endif
  var parsed = str2nr(vim9debug#dap#Str(value))
  return parsed > 0 ? parsed : fallback
enddef

def ExpandGadgetText(value: any, gadget: string): string
  var text = vim9debug#dap#Str(value)
  return vim9debug#gadgets#ExpandPath(text, gadget)
enddef

def ExecutableEvidence(command: list<any>): dict<any>
  var first = empty(command) ? '' : vim9debug#dap#Str(command[0])
  return {
    command: command,
    executable: first != '' && executable(first) == 1,
    resolved: first != '' ? exepath(first) : '',
  }
enddef

def AddRegistryEvidence(gadget: string): void
  var spec = vim9debug#gadgets#Get(gadget)
  result.registry = {
    adapter: get(spec, 'adapter', ''),
    transport: get(spec, 'transport', ''),
    install: get(spec, 'install', {}),
    templates: get(spec, 'templates', []),
  }
  result.adapter_command = vim9debug#gadgets#Command(gadget)
  result.adapter_command_evidence = ExecutableEvidence(result.adapter_command)

  var check_command: list<string> = []
  for part in AsList(get(spec, 'check', []))
    check_command->add(ExpandGadgetText(part, gadget))
  endfor
  result.check_command = check_command
  result.check_command_evidence = ExecutableEvidence(check_command)

  var expanded_env: dict<any> = {}
  for [key, value] in items(get(spec, 'env', {}))
    expanded_env[key] = ExpandGadgetText(value, gadget)
  endfor
  result.adapter_env = expanded_env

  var entries: list<string> = []
  var raw_entry: any = get(get(spec, 'install', {}), 'entry', '')
  for entry in AsList(raw_entry)
    entries->add(vim9debug#dap#Str(entry))
  endfor
  var entry_results: list<dict<any>> = []
  var dir = vim9debug#gadgets#Dir(gadget)
  for entry in entries
    var path = dir .. '/' .. entry
    entry_results->add({
      entry: entry,
      path: path,
      readable: filereadable(path) == 1,
      executable: executable(path) == 1,
    })
  endfor
  result.entries = entry_results
enddef

def RunInstall(): void
  var gadget = vim9debug#dap#Str(get(job, 'gadget', ''))
  result.phase = 'install'
  AddRegistryEvidence(gadget)
  Save()

  var started = vim9debug#installer#Install(gadget, {
    force: get(job, 'reinstall', false),
  })
  result.install = {
    initial: started,
    wait_completed: false,
    final: {},
    pass: false,
  }
  Save()

  var wait_ok = vim9debug#installer#Wait(AsNumber(get(job, 'install_timeout_ms', 300000), 300000))
  var final = vim9debug#installer#Status(gadget)
  final.output_tail = Tail(get(get(final, 'job', {}), 'output', []), 80)
  if has_key(final, 'job') && has_key(final.job, 'output')
    final.job.output = Tail(final.job.output, 80)
  endif
  AddRegistryEvidence(gadget)
  result.install.wait_completed = wait_ok
  result.install.final = final
  result.install.pass = wait_ok
    \ && vim9debug#installer#Installed(gadget)
    \ && get(final, 'state', '') ==# 'installed'
  result.pass = result.install.pass
  result.phase = 'install_done'
  Save()
enddef

def SnapshotStopped(watch_expression: string): dict<any>
  var scopes = vim9debug#variables#Scopes()
  var children: dict<any> = {}
  for scope in scopes
    var reference = vim9debug#dap#Str(get(scope, 'variablesReference', ''))
    if reference != ''
      children[reference] = vim9debug#variables#Children(reference)
    endif
  endfor
  var watch: dict<any> = {}
  if watch_expression != ''
    watch[watch_expression] = vim9debug#variables#WatchResult(watch_expression)
  endif
  return {
    info: vim9debug#session#Info(),
    stopped: vim9debug#session#Stopped(),
    frames: vim9debug#stack_trace#Frames(),
    scopes: scopes,
    children: children,
    watch: watch,
    variables_text: vim9debug#variables#Contents('variables'),
    watches_text: vim9debug#variables#Contents('watches'),
    stack_text: vim9debug#stack_trace#Contents(),
  }
enddef

def RunDebug(): void
  var gadget = vim9debug#dap#Str(get(job, 'gadget', ''))
  var watch_expression = vim9debug#dap#Str(get(job, 'watch', ''))
  result.phase = 'debug_start'
  AddRegistryEvidence(gadget)
  result.installed = vim9debug#installer#Installed(gadget)
  Save()

  vim9debug#breakpoints#Clear()
  vim9debug#breakpoints#Add(vim9debug#dap#Str(get(job, 'program', '')),
    AsNumber(get(job, 'breakpoint_line', 0), 0))
  result.breakpoints = vim9debug#breakpoints#Items()
  if watch_expression != ''
    vim9debug#session#AddWatch(watch_expression)
  endif

  var start_result = vim9debug#config#Start(vim9debug#dap#Str(get(job, 'config', '')))
  result.start_result = {
    ok: get(start_result, 'ok', false),
    error: get(start_result, 'error', ''),
    adapter: get(start_result, 'adapter', ''),
    transport: get(start_result, 'transport', ''),
    command: get(start_result, 'command', []),
    unresolved: get(start_result, 'unresolved', []),
    launch: get(start_result, 'launch', {}),
  }
  result.phase = 'debug_wait'
  Save()

  var timeout_ms = AsNumber(get(job, 'debug_timeout_ms', 30000), 30000)
  var started_at = reltime()
  var stopped_ready = false
  var saw_initialized = false
  var saw_launch = false
  var saw_stopped_event = false
  var last_info: dict<any> = {}
  while reltimefloat(reltime(started_at)) * 1000.0 < timeout_ms
    last_info = vim9debug#session#Info()
    var phase = vim9debug#dap#Str(get(last_info, 'phase', ''))
    var hooks = get(last_info, 'hooks', {})
    if phase ==# 'initialized' || !empty(get(last_info, 'capabilities', {}))
      saw_initialized = true
    endif
    if index(['configured', 'running', 'stopped'], phase) >= 0
      saw_launch = true
    endif
    if str2nr(vim9debug#dap#Str(get(hooks, 'stopped', 0))) > 0
      saw_stopped_event = true
    endif
    if phase ==# 'stopped'
      var scopes_count = str2nr(vim9debug#dap#Str(get(hooks, 'scopes', 0)))
      var variables_count = str2nr(vim9debug#dap#Str(get(hooks, 'variables', 0)))
      if scopes_count > 0 && variables_count > 0
        stopped_ready = true
        break
      endif
    endif
    if phase ==# 'error' || phase ==# 'terminated'
      break
    endif
    sleep 50m
  endwhile

  if stopped_ready && watch_expression != ''
    var watch_started = reltime()
    while empty(vim9debug#variables#WatchResult(watch_expression))
        \ && reltimefloat(reltime(watch_started)) * 1000.0 < 2500.0
      sleep 50m
    endwhile
  endif

  result.debug = {
    timeout_ms: timeout_ms,
    stopped_ready: stopped_ready,
    saw_initialized: saw_initialized,
    saw_launch: saw_launch,
    saw_stopped_event: saw_stopped_event,
    last_info: last_info,
    snapshot: (stopped_ready || get(last_info, 'phase', '') ==# 'stopped') ? SnapshotStopped(watch_expression) : {},
  }
  result.phase = stopped_ready ? 'stopped' : 'debug_not_stopped'
  Save()

  var continue_evidence: dict<any> = {requested: false, accepted: false}
  if stopped_ready
    continue_evidence.requested = vim9debug#Continue() ? true : false
    var continued_at = reltime()
    while reltimefloat(reltime(continued_at)) * 1000.0 < 2500.0
      var after = vim9debug#session#Info()
      var hooks_after = get(after, 'hooks', {})
      if get(after, 'phase', '') ==# 'running'
          \ || str2nr(vim9debug#dap#Str(get(hooks_after, 'continued', 0))) > 0
          \ || get(after, 'phase', '') ==# 'terminated'
        continue_evidence.accepted = true
        break
      endif
      sleep 50m
    endwhile
    continue_evidence.final_info = vim9debug#session#Info()
  endif
  result.continue = continue_evidence

  var console_output_lines = vim9debug#output#Contents('Console')
  var stderr_output_lines = vim9debug#output#Contents('stderr')
  var output_by_category: dict<any> = {}
  for output_category in vim9debug#output#Categories()
    output_by_category[output_category] = vim9debug#output#Contents(output_category)
  endfor

  var stop_invoked = vim9debug#session#IsActive() || vim9debug#session#HasTransport()
  var stop_returned = false
  var stop_error = ''
  if stop_invoked
    try
      stop_returned = vim9debug#session#Stop()
    catch
      stop_error = v:exception .. ' @ ' .. v:throwpoint
    endtry
  endif
  sleep 100m
  result.cleanup = {
    stop_invoked: stop_invoked,
    stop_returned: stop_returned,
    stop_error: stop_error,
    info_after_stop: vim9debug#session#Info(),
    transport_before_reset: vim9debug#session#HasTransport(),
    errors: vim9debug#session#Errors(),
    dap_counts: vim9debug#dap#Counts(),
    console_output: console_output_lines,
    stderr_output: stderr_output_lines,
    output_by_category: output_by_category,
  }
  vim9debug#Reset()
  result.cleanup.transport_after_reset = vim9debug#session#HasTransport()
  # Stop() is the public lifecycle boundary: a returned stop, inactive session
  # and terminated phase are the portable cleanup contract.  The two transport
  # flags above are retained as diagnostic evidence because stdio job handles
  # can remain observable for a short reaping window even after the process is
  # signalled and the session state has been detached.
  result.cleanup.pass = stop_returned
    \ && !get(result.cleanup.info_after_stop, 'active', true)
    \ && get(result.cleanup.info_after_stop, 'phase', '') ==# 'terminated'
  result.pass = stopped_ready && saw_initialized && continue_evidence.accepted
    \ && result.cleanup.pass && empty(result.cleanup.errors)
  result.phase = 'debug_done'
  Save()
enddef

try
  if job_path == '' || output_path == ''
    result.fatal = 'missing vim9debug_real_job or vim9debug_real_out'
    Save()
  else
    job = json_decode(join(readfile(job_path), "\n"))
    result.mode = vim9debug#dap#Str(get(job, 'mode', ''))
    result.gadget = vim9debug#dap#Str(get(job, 'gadget', ''))
    result.phase = 'loaded'
    Save()
    if result.mode ==# 'install'
      RunInstall()
    elseif result.mode ==# 'debug'
      RunDebug()
    else
      result.fatal = 'unknown mode: ' .. result.mode
      Save()
    endif
  endif
catch
  result.fatal = v:exception .. ' @ ' .. v:throwpoint
  try
    Save()
  catch
  endtry
endtry
