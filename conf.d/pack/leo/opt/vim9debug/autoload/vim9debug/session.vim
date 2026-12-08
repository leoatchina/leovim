vim9script
# vim9debug: debug session lifecycle and transport (pure Vim9 script).
#
# This is the "middle" of the plugin: it owns the adapter process/connection,
# turns raw channel reads into DAP messages through the engine in dap.vim, and
# drives the hook chain that keeps the UI in sync:
#
#   stopped -> threads -> stackTrace -> scopes -> variables
#           -> watches (evaluate) / output / breakpoint events
#
# Supported transports:
#   * stdio: job_start() with in_mode/out_mode/err_mode = "raw"
#   * tcp:   ch_open() with mode = "raw"
#
# Everything is asynchronous (Vim channel callbacks); the UI is updated from
# the response callbacks, and no callback is allowed to throw back into the
# message pump.

const DEFAULT_ADAPTER = 'mock'

var s_next_id = 0
var s_state: dict<any> = {}
var s_last_error = ''
var s_outgoing: list<string> = []
var s_flush_timer = -1

def Fresh(): dict<any>
  return {
    active: false,
    id: 0,
    adapter: '',
    transport: 'stdio',
    job: 0,
    channel: 0,
    stream: vim9debug#dap#NewStream(),
    phase: 'idle',
    config: {},
    capabilities: {},
    threads: [],
    frames: [],
    scopes: [],
    thread_id: 0,
    frame_id: 0,
    frame_index: -1,
    stopped: {},
    exit_code: -1,
    hooks: {},
    scope_pending: 0,
    watch_epoch: 0,
    watch_gen: {},
    watch_latest: {},
    hover_epoch: 0,
    hover_latest: 0,
    hover_token: 0,
    hover_context: {},
    initialized: false,
    launched: false,
    launch_sent: false,
    configured: false,
    launched_request: 'launch',
    errors: [],
  }
enddef

s_state = Fresh()

# ------------------------------------------------------------------ helpers

def Log(lines: list<string>): void
  if empty(lines)
    return
  endif
  try
    vim9debug#output#Append('Vim9Debug', lines)
  catch
    # The output view may not exist (headless use of the protocol engine).
  endtry
enddef

def Bump(name: string): void
  s_state.hooks[name] = get(s_state.hooks, name, 0) + 1
enddef

def HasJob(): bool
  var job: any = get(s_state, 'job', 0)
  return type(job) == v:t_job
enddef

def JobRunning(): bool
  var job: any = get(s_state, 'job', 0)
  if type(job) != v:t_job
    return false
  endif
  return job_status(job) ==# 'run'
enddef

def HasChannel(): bool
  var channel: any = get(s_state, 'channel', 0)
  return type(channel) == v:t_channel || type(channel) == v:t_number
enddef

# Channel/job callback arguments are compared with the transport owned by the
# current session.  Without this check an exit or close callback from the
# previous generation can terminate a session that was restarted immediately.
def SameChannel(candidate: any, current: any): bool
  if type(candidate) != v:t_channel && type(candidate) != v:t_number
    return false
  endif
  if type(current) != v:t_channel && type(current) != v:t_number
    return false
  endif
  return string(candidate) ==# string(current)
enddef

def SameJob(candidate: any, current: any): bool
  if type(candidate) != v:t_job || type(current) != v:t_job
    return false
  endif
  try
    return job_info(candidate).process == job_info(current).process
  catch
    return string(candidate) ==# string(current)
  endtry
enddef

def IsCurrentChannel(channel: any): bool
  return SameChannel(channel, get(s_state, 'channel', 0))
enddef

def IsCurrentJob(job: any): bool
  return SameJob(job, get(s_state, 'job', 0))
enddef

def ChannelOpen(): bool
  var channel: any = get(s_state, 'channel', 0)
  if type(channel) != v:t_channel && type(channel) != v:t_number
    return false
  endif
  return ch_status(channel) ==# 'open'
enddef

def Trace(text: string): void
  if get(g:, 'vim9debug_dap_log', 0)
    Log(['[dap] ' .. text])
  endif
enddef

def Fail(text: string): void
  s_state.errors->add(text)
  Log(['[session] ' .. text])
enddef

def MaybeConfigure(): void
  if get(s_state, 'initialized', false) && get(s_state, 'launch_sent', false)
    vim9debug#session#Configure()
  endif
enddef

# --------------------------------------------------------------- transport

def ConnectStdio(config: dict<any>): bool
  var command: any = get(config, 'command', [])
  if type(command) == v:t_string
    command = [command]
  endif
  if type(command) != v:t_list || empty(command)
    Fail('the stdio transport needs a non-empty command list')
    return false
  endif

  var options: dict<any> = {
    in_mode: 'raw',
    out_mode: 'raw',
    err_mode: 'raw',
    out_cb: function('vim9debug#session#OnRawOut'),
    err_cb: function('vim9debug#session#OnRawErr'),
    exit_cb: function('vim9debug#session#OnAdapterExit'),
  }
  var cwd: any = get(config, 'cwd', '')
  if type(cwd) == v:t_string && cwd != ''
    options.cwd = cwd
  endif
  var env: any = get(config, 'env', {})
  if type(env) == v:t_dict && !empty(env)
    options.env = env
  endif

  var job = job_start(command, options)
  if job_status(job) !=# 'run'
    Fail('the adapter process failed to start: ' .. vim9debug#dap#Str(command))
    return false
  endif
  s_state.job = job
  s_state.channel = job_getchannel(job)
  Log(['[session] adapter started (stdio): ' .. vim9debug#dap#Str(command)])
  return true
enddef

def OpenTcpChannel(host: string, port: number, wait_ms: number): any
  try
    return ch_open(host .. ':' .. port, {
      mode: 'raw',
      callback: function('vim9debug#session#OnRawOut'),
      close_cb: function('vim9debug#session#OnChannelClose'),
      waittime: wait_ms,
      timeout: wait_ms,
    })
  catch
    return 0
  endtry
enddef

def BindTcpCommand(command: list<any>, port: number, host: string): list<string>
  var bound: list<string> = []
  for item in command
    var text = vim9debug#dap#Str(item)
    text = substitute(text, '\${port}', string(port), 'g')
    text = substitute(text, '\${host}', escape(host, '\&'), 'g')
    text = substitute(text, '\${listenOn}', escape(host, '\&'), 'g')
    bound->add(text)
  endfor
  return bound
enddef

def CandidatePort(attempt: number): number
  var seed = float2nr(reltimefloat(reltime()) * 1000000.0)
  return 20000 + (seed + s_state.id * 977 + attempt * 7919) % 20000
enddef

def StopOwnedJob(job: any): void
  if type(job) == v:t_job && job_status(job) ==# 'run'
    silent! job_stop(job, 'term')
  endif
enddef

# Start a TCP-speaking adapter process and connect to the port it opens.  A
# small retry loop is required because the listener is created asynchronously
# after the process starts.  The successful channel is retained; failed probes
# are connection refusals and never reach the adapter.
def ConnectManagedTcp(config: dict<any>): bool
  var command_value: any = get(config, 'command', [])
  var base_command: list<any> = type(command_value) == v:t_list ? command_value : [command_value]
  var host = vim9debug#dap#Str(get(config, 'host', '127.0.0.1'))
  if host == ''
    host = '127.0.0.1'
  endif
  var configured_port = str2nr(vim9debug#dap#Str(get(config, 'port', 0)))
  var attempts = configured_port > 0 ? 1 : 3
  var attempt = 0
  while attempt < attempts
    var port = configured_port > 0 ? configured_port : CandidatePort(attempt)
    var command = BindTcpCommand(base_command, port, host)
    var options: dict<any> = {
      in_io: 'null',
      out_mode: 'raw',
      err_mode: 'raw',
      out_cb: function('vim9debug#session#OnManagedOut'),
      err_cb: function('vim9debug#session#OnManagedErr'),
      exit_cb: function('vim9debug#session#OnAdapterExit'),
    }
    var cwd: any = get(config, 'cwd', '')
    if type(cwd) == v:t_string && cwd != ''
      options.cwd = cwd
    endif
    var env: any = get(config, 'env', {})
    if type(env) == v:t_dict && !empty(env)
      options.env = env
    endif

    var job = job_start(command, options)
    if job_status(job) ==# 'run'
      var tries = 0
      while tries < 30
        if job_status(job) !=# 'run'
          break
        endif
        var channel = OpenTcpChannel(host, port, 100)
        if (type(channel) == v:t_channel || type(channel) == v:t_number)
            && ch_status(channel) ==# 'open'
          s_state.job = job
          s_state.channel = channel
          config.port = port
          config.host = host
          config.command = command
          Log(['[session] adapter started (tcp): ' .. vim9debug#dap#Str(command)])
          Log(['[session] connected to adapter (tcp): ' .. host .. ':' .. port])
          return true
        endif
        sleep 100m
        tries += 1
      endwhile
      StopOwnedJob(job)
    else
      Fail('the adapter process failed to start: ' .. vim9debug#dap#Str(command))
    endif
    attempt += 1
  endwhile
  Fail('tcp adapter did not open its listener within the connection deadline')
  return false
enddef

def ConnectTcp(config: dict<any>): bool
  var command_value: any = get(config, 'command', [])
  if type(command_value) == v:t_string
    command_value = [command_value]
  endif
  if type(command_value) == v:t_list && !empty(command_value)
    return ConnectManagedTcp(config)
  endif

  var host = vim9debug#dap#Str(get(config, 'host', '127.0.0.1'))
  var port = str2nr(vim9debug#dap#Str(get(config, 'port', 0)))
  if port <= 0
    Fail('the tcp transport needs a positive port')
    return false
  endif

  var channel = OpenTcpChannel(host, port, 3000)
  if type(channel) != v:t_channel && type(channel) != v:t_number
    Fail('tcp connect failed')
    return false
  endif
  if ch_status(channel) !=# 'open'
    Fail('tcp connect failed: ' .. ch_status(channel))
    return false
  endif
  s_state.channel = channel
  Log(['[session] connected to external adapter (tcp): ' .. host .. ':' .. port])
  return true
enddef

def CloseTransport(): void
  # Detach the state before asking Vim to close the transport: close/exit
  # callbacks can be delivered synchronously and must then be recognised as
  # belonging to an old generation rather than to a future session.
  var job: any = get(s_state, 'job', 0)
  var channel: any = get(s_state, 'channel', 0)
  s_state.job = 0
  s_state.channel = 0
  if type(job) == v:t_job && job_status(job) ==# 'run'
    silent! job_stop(job, 'term')
  endif
  if (type(channel) == v:t_channel || type(channel) == v:t_number)
      && ch_status(channel) ==# 'open'
    silent! ch_close(channel)
  endif
enddef

# ------------------------------------------------------------------- start

legacy def vim9debug#session#Start(config: dict<any> = {}): dict<any>
  if vim9debug#session#IsActive()
    vim9debug#ui#Message('a debug session is already active (id ' .. s_state.id .. ')')
    return vim9debug#session#Info()
  endif

  s_next_id += 1
  s_state = Fresh()
  s_last_error = ''
  s_state.active = true
  s_state.id = s_next_id
  s_state.config = deepcopy(config)
  s_state.adapter = vim9debug#dap#Str(get(config, 'adapter', DEFAULT_ADAPTER))
  s_state.transport = vim9debug#dap#Str(get(config, 'transport', 'stdio'))
  s_state.phase = 'starting'
  s_state.launched_request = vim9debug#dap#Str(get(config, 'request', 'launch'))
  s_outgoing = []
  s_flush_timer = -1

  if !vim9debug#ui#IsActive()
    vim9debug#ui#Start()
  endif

  vim9debug#dap#Reset()
  vim9debug#dap#SetSender('vim9debug#session#Write')
  vim9debug#dap#SetEventHandler('vim9debug#session#OnEvent')

  Log(['[session ' .. s_state.id .. '] starting adapter=' .. s_state.adapter
    .. ' transport=' .. s_state.transport])

  var connected = false
  if s_state.transport ==# 'tcp'
    connected = ConnectTcp(s_state.config)
  else
    connected = ConnectStdio(s_state.config)
  endif
  if !connected
    s_state.phase = 'error'
    s_state.active = false
    vim9debug#ui#Message('failed to start the debug adapter', true)
    return vim9debug#session#Info()
  endif

  vim9debug#session#Send('initialize', InitializeArguments(),
    'vim9debug#session#OnInitializeResponse',
    'vim9debug#session#OnRequestError')
  return vim9debug#session#Info()
enddef

def InitializeArguments(): dict<any>
  return {
    clientID: 'vim9debug',
    clientName: 'vim9debug',
    adapterID: s_state.adapter,
    locale: 'en-US',
    linesStartAt1: true,
    columnsStartAt1: true,
    pathFormat: 'path',
    supportsVariableType: true,
    supportsVariablePaging: false,
    supportsRunInTerminalRequest: true,
  }
enddef

legacy def vim9debug#session#IsActive(): bool
  return get(s_state, 'active', false)
enddef

# True while an adapter process or channel is still owned by this module,
# including the short-lived error paths where the session never became active.
legacy def vim9debug#session#HasTransport(): bool
  return HasJob() || HasChannel()
enddef

legacy def vim9debug#session#Id(): number
  return get(s_state, 'id', 0)
enddef

legacy def vim9debug#session#Phase(): string
  return get(s_state, 'phase', 'idle')
enddef

legacy def vim9debug#session#Info(): dict<any>
  return {
    id: get(s_state, 'id', 0),
    active: get(s_state, 'active', false),
    phase: get(s_state, 'phase', 'idle'),
    adapter: get(s_state, 'adapter', ''),
    transport: get(s_state, 'transport', ''),
    threads: len(get(s_state, 'threads', [])),
    frames: len(get(s_state, 'frames', [])),
    scopes: len(get(s_state, 'scopes', [])),
    thread_id: get(s_state, 'thread_id', 0),
    frame_id: get(s_state, 'frame_id', 0),
    frame_index: get(s_state, 'frame_index', -1),
    exit_code: get(s_state, 'exit_code', -1),
    hooks: copy(get(s_state, 'hooks', {})),
    errors: copy(get(s_state, 'errors', [])),
    pending: vim9debug#dap#PendingCount(),
    capabilities: copy(get(s_state, 'capabilities', {})),
    watch_epoch: get(s_state, 'watch_epoch', 0),
    watch_generations: copy(get(s_state, 'watch_gen', {})),
    hover_epoch: get(s_state, 'hover_epoch', 0),
    hover_token: get(s_state, 'hover_token', 0),
    hover_latest: get(s_state, 'hover_latest', 0),
  }
enddef

legacy def vim9debug#session#Hooks(): dict<any>
  return copy(get(s_state, 'hooks', {}))
enddef

legacy def vim9debug#session#Capabilities(): dict<any>
  return copy(get(s_state, 'capabilities', {}))
enddef

legacy def vim9debug#session#Stopped(): dict<any>
  return deepcopy(get(s_state, 'stopped', {}))
enddef

# ------------------------------------------------------- transport callbacks

# Vim does not deliver a ch_sendraw() issued from inside a channel callback to
# the other side, so writes are queued and flushed from a zero-delay timer.
legacy def vim9debug#session#Write(payload: string): void
  s_outgoing->add(payload)
  if s_flush_timer > 0
    return
  endif
  try
    s_flush_timer = timer_start(0, function('vim9debug#session#FlushOutgoing'))
  catch
    s_flush_timer = -1
    vim9debug#session#FlushOutgoing(-1)
  endtry
enddef

legacy def vim9debug#session#FlushOutgoing(timer: number): void
  s_flush_timer = -1
  if empty(s_outgoing)
    return
  endif
  var queued = s_outgoing
  s_outgoing = []
  for payload in queued
    WriteNow(payload)
  endfor
enddef

def WriteNow(payload: string): void
  if ChannelOpen()
    try
      ch_sendraw(s_state.channel, payload)
    catch
      Fail('write to the adapter failed: ' .. v:exception)
    endtry
    return
  endif
  if JobRunning()
    try
      ch_sendraw(job_getchannel(s_state.job), payload)
    catch
      Fail('write to the adapter failed: ' .. v:exception)
    endtry
    return
  endif
  Fail('no open adapter channel')
enddef

legacy def vim9debug#session#OnRawOut(channel: any, message: string): void
  vim9debug#session#Feed(message)
enddef

legacy def vim9debug#session#OnManagedOut(channel: any, message: string): void
  for line in split(message, "\n", true)
    if line != ''
      Log(['[adapter stdout] ' .. line])
    endif
  endfor
enddef

legacy def vim9debug#session#OnManagedErr(channel: any, message: string): void
  vim9debug#session#OnRawErr(channel, message)
enddef

legacy def vim9debug#session#OnRawErr(channel: any, message: string): void
  try
    vim9debug#output#Append('stderr', split(message, "\n", true))
  catch
  endtry
  for line in split(message, "\n", true)
    if line != ''
      Log(['[stderr] ' .. line])
    endif
  endfor
enddef

legacy def vim9debug#session#OnChannelClose(channel: any): void
  if !IsCurrentChannel(channel)
    return
  endif
  if get(s_state, 'phase', 'idle') !=# 'terminated'
    vim9debug#session#Terminate('adapter closed the connection')
  endif
enddef

legacy def vim9debug#session#OnAdapterExit(job: any, status: number): void
  if !IsCurrentJob(job)
    return
  endif
  var phase = get(s_state, 'phase', 'idle')
  s_state.exit_code = status
  Log(['[session] adapter exited with status ' .. status .. ' (phase ' .. phase .. ')'])
  if phase !=# 'terminated'
    vim9debug#session#Terminate('adapter exited (status ' .. status .. ')')
  endif
enddef

# Feed raw bytes into the DAP decoder and dispatch every complete message.
legacy def vim9debug#session#Feed(chunk: string): number
  if !get(s_state, 'active', false)
    return 0
  endif
  var frames = vim9debug#dap#Feed(s_state.stream, chunk)
  for message in frames
    vim9debug#dap#HandleMessage(message)
  endfor
  var last = vim9debug#dap#LastError()
  if last != '' && last != s_last_error
    s_last_error = last
    Fail('protocol: ' .. last)
  endif
  return len(frames)
enddef

legacy def vim9debug#session#Send(command: string, args: dict<any> = {}, callback: any = '', error_callback: any = '', callback_args: list<any> = [], error_args: list<any> = []): number
  if !get(s_state, 'active', false)
    return -1
  endif
  return vim9debug#dap#SendRequest(command, args, callback, error_callback,
    callback_args, error_args)
enddef

legacy def vim9debug#session#Pending(): list<string>
  return vim9debug#dap#Pending()
enddef

legacy def vim9debug#session#Errors(): list<string>
  return copy(get(s_state, 'errors', []))
enddef

# ------------------------------------------------------------- initialize

legacy def vim9debug#session#OnInitializeResponse(body: dict<any>): void
  s_state.capabilities = deepcopy(body)
  s_state.phase = 'initialized'
  var lines: list<string> = ['[session] adapter initialized']
  if get(body, 'supportsSetVariable', false)
    lines->add('[session] setVariable supported')
  endif
  Log(lines)

  var launch_args: any = get(s_state.config, 'launch', {})
  if type(launch_args) != v:t_dict
    launch_args = {}
  endif
  vim9debug#session#Send(s_state.launched_request, launch_args,
    'vim9debug#session#OnLaunchResponse',
    'vim9debug#session#OnRequestError')
  s_state.launch_sent = true
  MaybeConfigure()
enddef

legacy def vim9debug#session#OnLaunchResponse(body: dict<any>): void
  s_state.launched = true
  s_state.phase = 'running'
  Log(['[session] ' .. s_state.launched_request .. ' accepted'])
  if !empty(body)
    Trace('launch response: ' .. vim9debug#dap#Str(body))
  endif
  MaybeConfigure()
enddef

# The adapter announced it is ready: push breakpoints and finish configuration.
legacy def vim9debug#session#Configure(): void
  if get(s_state, 'configured', false)
    return
  endif
  s_state.configured = true
  vim9debug#breakpoints#SyncToAdapter()
  vim9debug#breakpoints#SendExceptionBreakpoints()
  vim9debug#session#Send('configurationDone', {},
    'vim9debug#session#OnConfigurationDone',
    'vim9debug#session#OnRequestError')
  if get(s_state, 'phase', '') !=# 'stopped'
    s_state.phase = 'configured'
  endif
  Log(['[session] configuration done'])
enddef

legacy def vim9debug#session#OnConfigurationDone(body: dict<any>): void
  Trace('configurationDone ok')
  if get(s_state, 'phase', '') ==# 'configured'
    s_state.phase = 'running'
  endif
enddef

legacy def vim9debug#session#OnRequestError(error: dict<any>, extra: list<any> = []): void
  var message = vim9debug#dap#Str(get(error, 'message', 'request failed'))
  if !empty(extra)
    message = vim9debug#dap#Str(extra[0]) .. ': ' .. message
  endif
  Fail(message)
  vim9debug#ui#Message(message, true)
enddef

# ---------------------------------------------------------------- events

legacy def vim9debug#session#OnEvent(event: string, body: dict<any>): void
  s_state.hooks[event] = get(s_state.hooks, event, 0) + 1

  if event ==# 'initialized'
    s_state.initialized = true
    MaybeConfigure()
  elseif event ==# 'stopped'
    HandleStopped(body)
  elseif event ==# 'continued'
    s_state.phase = 'running'
    InvalidateHover()
    vim9debug#code#ClearPC()
    Log(['[session] continued'])
  elseif event ==# 'output'
    Bump('output')
    vim9debug#output#OnOutputEvent(body)
  elseif event ==# 'terminated'
    vim9debug#session#Terminate('adapter terminated the session')
  elseif event ==# 'exited'
    s_state.exit_code = str2nr(vim9debug#dap#Str(get(body, 'exitCode', -1)))
    Log(['[session] debuggee exited with code ' .. s_state.exit_code])
  elseif event ==# 'thread'
    HandleThreadEvent(body)
  elseif event ==# 'breakpoint'
    vim9debug#breakpoints#OnBreakpointEvent(body)
  elseif event ==# 'reverseRequest'
    Log(['[session] refused reverse request: ' .. vim9debug#dap#Str(get(body, 'command', ''))])
  elseif event ==# 'process' || event ==# 'capabilities' || event ==# 'module'
      || event ==# 'loadedSource' || event ==# 'progress'
    Trace('event ' .. event)
  else
    Trace('ignored event ' .. event)
  endif
enddef

def HandleStopped(body: dict<any>): void
  s_state.stopped = deepcopy(body)
  s_state.phase = 'stopped'
  var thread_id = str2nr(vim9debug#dap#Str(get(body, 'threadId', s_state.thread_id)))
  if thread_id > 0
    s_state.thread_id = thread_id
  endif
  Log(['[session] stopped: reason=' .. vim9debug#dap#Str(get(body, 'reason', 'unknown'))
    .. ' thread=' .. s_state.thread_id])
  # Hook 1: the adapter knows which threads exist.
  vim9debug#session#Send('threads', {},
    'vim9debug#session#OnThreads',
    'vim9debug#session#OnThreadsError')
enddef

legacy def vim9debug#session#OnThreads(body: dict<any>): void
  Bump('threads')
  var threads: any = get(body, 'threads', [])
  if type(threads) != v:t_list
    threads = []
  endif
  s_state.threads = deepcopy(threads)
  if s_state.thread_id <= 0 && !empty(threads)
    s_state.thread_id = str2nr(vim9debug#dap#Str(get(threads[0], 'id', 1)))
  endif
  vim9debug#stack_trace#SetThreads(s_state.threads, s_state.thread_id)
  FetchStackTrace(s_state.thread_id)
enddef

legacy def vim9debug#session#OnThreadsError(error: dict<any>): void
  Fail('threads: ' .. vim9debug#dap#Str(get(error, 'message', 'failed')))
  FetchStackTrace(s_state.thread_id > 0 ? s_state.thread_id : 1)
enddef

def FetchStackTrace(thread_id: number): void
  var id = thread_id
  if id <= 0
    id = 1
  endif
  s_state.thread_id = id
  vim9debug#session#Send('stackTrace',
    {threadId: id, startFrame: 0, levels: 25},
    'vim9debug#session#OnStackTrace',
    'vim9debug#session#OnStackTraceError')
enddef

legacy def vim9debug#session#OnStackTrace(body: dict<any>): void
  Bump('stackTrace')
  var frames: any = get(body, 'stackFrames', get(body, 'frames', []))
  if type(frames) != v:t_list
    frames = []
  endif
  s_state.frames = deepcopy(frames)
  s_state.frame_index = empty(frames) ? -1 : 0
  vim9debug#stack_trace#SetFrames(s_state.frames, s_state.frame_index)
  vim9debug#stack_trace#RenderFrames()
  if empty(frames)
    vim9debug#variables#SetScopes([])
    vim9debug#variables#RenderTree()
    return
  endif
  ShowFrame(0)
enddef

legacy def vim9debug#session#OnStackTraceError(error: dict<any>): void
  Fail('stackTrace: ' .. vim9debug#dap#Str(get(error, 'message', 'failed')))
  vim9debug#stack_trace#SetFrames([], -1)
  vim9debug#stack_trace#RenderFrames()
enddef

# Select a frame: move the PC sign, refresh scopes and the variables tree.
legacy def vim9debug#session#ShowFrame(index: number): bool
  if index < 0 || index >= len(s_state.frames)
    return false
  endif
  s_state.frame_index = index
  InvalidateHover()
  var frame: dict<any> = s_state.frames[index]
  s_state.frame_id = str2nr(vim9debug#dap#Str(get(frame, 'id', 0)))
  vim9debug#stack_trace#SetFrames(s_state.frames, index)
  vim9debug#stack_trace#RenderFrames()
  vim9debug#code#ShowPC(frame)
  try
    execute 'doautocmd <nomodeline> User Vim9DebugJumpedToFrame'
  catch
  endtry
  FetchScopes(s_state.frame_id)
  return true
enddef

def FetchScopes(frame_id: number): void
  if frame_id <= 0
    vim9debug#variables#SetScopes([])
    vim9debug#variables#RenderTree()
    return
  endif
  vim9debug#session#Send('scopes', {frameId: frame_id},
    'vim9debug#session#OnScopes',
    'vim9debug#session#OnScopesError')
enddef

legacy def vim9debug#session#OnScopes(body: dict<any>, extra: list<any> = []): void
  Bump('scopes')
  var scopes: any = get(body, 'scopes', [])
  if type(scopes) != v:t_list
    scopes = []
  endif
  s_state.scopes = deepcopy(scopes)
  vim9debug#variables#SetScopes(s_state.scopes)
  s_state.scope_pending = len(s_state.scopes)

  if s_state.scope_pending <= 0
    vim9debug#variables#RenderTree()
    EvaluateWatches()
    return
  endif

  var index = 0
  for scope in s_state.scopes
    var reference = str2nr(vim9debug#dap#Str(get(scope, 'variablesReference', 0)))
    var key = reference > 0 ? vim9debug#dap#Str(reference) : 'scope:' .. index
    if reference > 0
      vim9debug#session#Send('variables', {variablesReference: reference},
        'vim9debug#session#OnScopeVariables',
        'vim9debug#session#OnScopeVariablesError',
        [key], [key])
    else
      vim9debug#variables#SetChildren(key, [])
      s_state.scope_pending -= 1
    endif
    index += 1
  endfor

  if s_state.scope_pending <= 0
    vim9debug#variables#RenderTree()
    EvaluateWatches()
  endif
enddef

legacy def vim9debug#session#OnScopesError(error: dict<any>): void
  Fail('scopes: ' .. vim9debug#dap#Str(get(error, 'message', 'failed')))
  vim9debug#variables#SetScopes([])
  vim9debug#variables#RenderTree()
enddef

def ScopeFetchDone(key: string): void
  if s_state.scope_pending > 0
    s_state.scope_pending -= 1
  endif
  if s_state.scope_pending <= 0
    vim9debug#variables#RenderTree()
    EvaluateWatches()
  endif
enddef

legacy def vim9debug#session#OnScopeVariables(body: dict<any>, key: string): void
  Bump('variables')
  var variables: any = get(body, 'variables', [])
  if type(variables) != v:t_list
    variables = []
  endif
  vim9debug#variables#SetChildren(key, variables)
  ScopeFetchDone(key)
enddef

legacy def vim9debug#session#OnScopeVariablesError(error: dict<any>, key: string): void
  Fail('variables(' .. key .. '): ' .. vim9debug#dap#Str(get(error, 'message', 'failed')))
  vim9debug#variables#SetChildren(key, [])
  ScopeFetchDone(key)
enddef

def HandleThreadEvent(body: dict<any>): void
  var reason = vim9debug#dap#Str(get(body, 'reason', ''))
  var thread_id = str2nr(vim9debug#dap#Str(get(body, 'threadId', 0)))
  Trace('thread ' .. reason .. ' ' .. thread_id)
  # Threads come and go while the debuggee runs; refresh the list when the
  # session is not stopped so the StackTrace window does not go stale.
  if get(s_state, 'phase', '') !=# 'stopped' && get(s_state, 'active', false)
    vim9debug#session#Send('threads', {}, 'vim9debug#session#OnThreadsRefresh', '')
  endif
enddef

legacy def vim9debug#session#OnThreadsRefresh(body: dict<any>): void
  var threads: any = get(body, 'threads', [])
  if type(threads) != v:t_list
    threads = []
  endif
  s_state.threads = deepcopy(threads)
  vim9debug#stack_trace#SetThreads(s_state.threads, s_state.thread_id)
  vim9debug#stack_trace#RenderFrames()
enddef

# ----------------------------------------------------------------- output

legacy def vim9debug#session#OnOutputEvent(body: dict<any>): void
  vim9debug#output#OnOutputEvent(body)
enddef

# ------------------------------------------------------- execution requests

def ExecutionRequest(command: string): bool
  if !get(s_state, 'active', false)
    vim9debug#ui#Message('no active debug session')
    return false
  endif
  InvalidateHover()
  if s_state.thread_id <= 0
    s_state.thread_id = 1
  endif
  s_state.phase = 'running'
  vim9debug#session#Send(command, {threadId: s_state.thread_id},
    'vim9debug#session#OnExecutionResponse',
    'vim9debug#session#OnRequestError')
  return true
enddef

legacy def vim9debug#session#OnExecutionResponse(body: dict<any>): void
  Trace('execution request accepted')
enddef

legacy def vim9debug#session#Continue(): bool
  vim9debug#code#ClearPC()
  return ExecutionRequest('continue')
enddef

legacy def vim9debug#session#Pause(): bool
  return ExecutionRequest('pause')
enddef

legacy def vim9debug#session#StepOver(): bool
  return ExecutionRequest('next')
enddef

legacy def vim9debug#session#StepInto(): bool
  return ExecutionRequest('stepIn')
enddef

legacy def vim9debug#session#StepOut(): bool
  return ExecutionRequest('stepOut')
enddef

legacy def vim9debug#session#JumpToFrame(lnum: number): bool
  if empty(get(s_state, 'frames', []))
    vim9debug#ui#Message('no stack frames yet')
    return false
  endif
  var index = vim9debug#stack_trace#FrameIndexAt(lnum)
  if index < 0
    vim9debug#ui#Message('no stack frame on this line')
    return false
  endif
  return vim9debug#session#ShowFrame(index)
enddef

# ---------------------------------------------------------------- evaluate

legacy def vim9debug#session#Evaluate(expression: string): number
  if !get(s_state, 'active', false)
    vim9debug#ui#Message('no active debug session')
    return 0
  endif
  var args: dict<any> = {expression: expression, context: 'repl'}
  if s_state.frame_id > 0
    args.frameId = s_state.frame_id
  endif
  return vim9debug#session#Send('evaluate', args,
    'vim9debug#session#OnEvaluate',
    'vim9debug#session#OnEvaluateError',
    [expression], [expression])
enddef

legacy def vim9debug#session#OnEvaluate(body: dict<any>, expression: string): void
  Bump('evaluate')
  var lines: list<string> = ['expression: ' .. expression]
  var result = vim9debug#dap#Str(get(body, 'value', get(body, 'result', '')))
  var type_name = vim9debug#dap#Str(get(body, 'type', ''))
  if type_name != ''
    lines->add(result .. ' (' .. type_name .. ')')
  else
    lines->add(result)
  endif
  vim9debug#ui#EvalPopup(lines)
  Log(['[session] eval ' .. expression .. ' = ' .. result])
enddef

legacy def vim9debug#session#OnEvaluateError(error: dict<any>, expression: string): void
  Bump('evaluate_errors')
  var message = vim9debug#dap#Str(get(error, 'message', 'evaluate failed'))
  vim9debug#ui#EvalPopup(['expression: ' .. expression, '<error> ' .. message])
  Fail('evaluate ' .. expression .. ': ' .. message)
enddef

# ------------------------------------------------------------------ watches

def EvaluateWatch(expression: string): void
  var args: dict<any> = {expression: expression, context: 'watch'}
  if s_state.frame_id > 0
    args.frameId = s_state.frame_id
  endif
  var generation = str2nr(vim9debug#dap#Str(get(s_state.watch_gen, expression, 0)))
  var session_id = get(s_state, 'id', 0)
  var epoch = get(s_state, 'watch_epoch', 0)
  # Vim's event loop cannot interleave another request between this arithmetic
  # and Send(), so the next sequence number is the identity of this request.
  var request_seq = vim9debug#dap#Seq() + 1
  var actual_seq = vim9debug#session#Send('evaluate', args,
    'vim9debug#session#OnWatchResult',
    'vim9debug#session#OnWatchError',
    [expression, generation, session_id, epoch, request_seq],
    [expression, generation, session_id, epoch, request_seq])
  if actual_seq > 0
    s_state.watch_latest[expression] = actual_seq
  endif
enddef

def WatchResponseCurrent(expression: string, generation: number, session_id: number, epoch: number, request_seq: number): bool
  if !get(s_state, 'active', false)
    return false
  endif
  if session_id != get(s_state, 'id', -1) || epoch != get(s_state, 'watch_epoch', -1)
    return false
  endif
  if generation != str2nr(vim9debug#dap#Str(get(s_state.watch_gen, expression, 0)))
    return false
  endif
  if request_seq != str2nr(vim9debug#dap#Str(get(s_state.watch_latest, expression, 0)))
    return false
  endif
  return index(vim9debug#variables#WatchExpressions(), expression) >= 0
enddef

def NoteStaleWatch(expression: string, generation: number, session_id: number, epoch: number, request_seq: number): bool
  if WatchResponseCurrent(expression, generation, session_id, epoch, request_seq)
    return false
  endif
  Bump('watch_stale')
  return true
enddef

def EvaluateWatches(): void
  for expression in vim9debug#variables#WatchExpressions()
    EvaluateWatch(expression)
  endfor
enddef

legacy def vim9debug#session#OnWatchResult(body: dict<any>, expression: string, generation: number = 0, session_id: number = 0, epoch: number = 0, request_seq: number = 0): void
  if NoteStaleWatch(expression, generation, session_id, epoch, request_seq)
    return
  endif
  Bump('evaluate')
  vim9debug#variables#SetWatchResult(expression, body)
  vim9debug#variables#RenderWatches()
enddef

legacy def vim9debug#session#OnWatchError(error: dict<any>, expression: string, generation: number = 0, session_id: number = 0, epoch: number = 0, request_seq: number = 0): void
  if NoteStaleWatch(expression, generation, session_id, epoch, request_seq)
    return
  endif
  Bump('evaluate_errors')
  vim9debug#variables#SetWatchError(expression,
    vim9debug#dap#Str(get(error, 'message', 'evaluate failed')))
  vim9debug#variables#RenderWatches()
enddef

legacy def vim9debug#session#AddWatch(expression: string): bool
  var expr = trim(expression)
  if expr == ''
    vim9debug#ui#Message('a watch needs an expression')
    return false
  endif
  var is_new = index(vim9debug#variables#WatchExpressions(), expr) < 0
  vim9debug#variables#AddWatchExpression(expr)
  if is_new || !has_key(s_state.watch_gen, expr)
    s_state.watch_gen[expr] = str2nr(vim9debug#dap#Str(get(s_state.watch_gen, expr, 0))) + 1
  endif
  if !get(s_state, 'active', false)
    # Without an adapter the expression is still listed, so the UI stays
    # usable while the user prepares a session.
    vim9debug#variables#RenderWatches()
    vim9debug#ui#Message('watch added (no active session): ' .. expr)
    return true
  endif
  EvaluateWatch(expr)
  vim9debug#variables#RenderWatches()
  return true
enddef

legacy def vim9debug#session#RemoveWatch(expression: string): bool
  var expr = trim(expression)
  if !vim9debug#variables#RemoveWatchExpression(expr)
    return false
  endif
  # Invalidate every in-flight watch response.  The expression generation is
  # retained (and incremented) so re-adding the same text forms a new logical
  # watch rather than accepting a response produced for the deleted one.
  s_state.watch_epoch = get(s_state, 'watch_epoch', 0) + 1
  s_state.watch_gen[expr] = str2nr(vim9debug#dap#Str(get(s_state.watch_gen, expr, 0))) + 1
  s_state.watch_latest[expr] = 0
  vim9debug#variables#RenderWatches()
  return true
enddef

legacy def vim9debug#session#RemoveWatchExpression(expression: string): bool
  return vim9debug#session#RemoveWatch(expression)
enddef

# --------------------------------------------------------------- variables

legacy def vim9debug#session#ExpandVariable(): bool
  var node = vim9debug#variables#NodeAtCursor()
  if empty(node) || index(['variable', 'watch'], get(node, 'kind', '')) < 0
    vim9debug#ui#Message('place the cursor on a variable or watch to expand it')
    return false
  endif
  var key = vim9debug#dap#Str(get(node, 'key', ''))
  var reference = str2nr(vim9debug#dap#Str(get(node, 'ref', 0)))
  if reference <= 0 || key == ''
    vim9debug#ui#Message('this value cannot be expanded')
    return false
  endif

  if get(node, 'tree', 'variables') ==# 'watches'
    if vim9debug#variables#IsWatchExpanded(key)
      vim9debug#variables#SetWatchExpanded(key, false)
      vim9debug#variables#RenderWatches()
      return true
    endif
    if vim9debug#variables#HasWatchChildren(reference)
      vim9debug#variables#SetWatchExpanded(key, true)
      vim9debug#variables#RenderWatches()
      return true
    endif
    if !get(s_state, 'active', false)
      vim9debug#ui#Message('no active debug session')
      return false
    endif
    vim9debug#session#Send('variables', {variablesReference: reference},
      'vim9debug#session#OnExpandWatchVariables',
      'vim9debug#session#OnExpandError',
      [key, reference], [key])
    return true
  endif

  if vim9debug#variables#IsExpanded(key)
    vim9debug#variables#SetExpanded(key, false)
    vim9debug#variables#RenderTree()
    return true
  endif
  if vim9debug#variables#HasChildren(key)
    vim9debug#variables#SetExpanded(key, true)
    vim9debug#variables#RenderTree()
    return true
  endif
  if !get(s_state, 'active', false)
    vim9debug#ui#Message('no active debug session')
    return false
  endif
  vim9debug#session#Send('variables', {variablesReference: reference},
    'vim9debug#session#OnExpandVariables',
    'vim9debug#session#OnExpandError',
    [key], [key])
  return true
enddef

legacy def vim9debug#session#OnExpandWatchVariables(body: dict<any>, key: string, reference: number): void
  Bump('variables')
  var variables: any = get(body, 'variables', [])
  if type(variables) != v:t_list
    variables = []
  endif
  vim9debug#variables#SetWatchChildren(reference, variables)
  vim9debug#variables#SetWatchExpanded(key, true)
  vim9debug#variables#RenderWatches()
enddef

legacy def vim9debug#session#OnExpandVariables(body: dict<any>, key: string): void
  Bump('variables')
  var variables: any = get(body, 'variables', [])
  if type(variables) != v:t_list
    variables = []
  endif
  vim9debug#variables#SetChildren(key, variables)
  vim9debug#variables#SetExpanded(key, true)
  vim9debug#variables#RenderTree()
enddef

legacy def vim9debug#session#OnExpandError(error: dict<any>, key: string): void
  Fail('expand ' .. key .. ': ' .. vim9debug#dap#Str(get(error, 'message', 'failed')))
  vim9debug#ui#Message('expanding this value failed', true)
enddef

legacy def vim9debug#session#SetVariable(reference: number, name: string, value: string): bool
  if !get(s_state, 'active', false)
    vim9debug#ui#Message('no active debug session')
    return false
  endif
  if reference <= 0 || name == ''
    vim9debug#ui#Message('cannot set this value')
    return false
  endif
  vim9debug#session#Send('setVariable',
    {variablesReference: reference, name: name, value: value},
    'vim9debug#session#OnSetVariable',
    'vim9debug#session#OnSetVariableError',
    [reference, name], [reference, name])
  return true
enddef

legacy def vim9debug#session#OnSetVariable(body: dict<any>, reference: number, name: string): void
  Bump('setVariable')
  vim9debug#variables#UpdateVariable(reference, name, body)
  Log(['[session] set ' .. name .. ' = ' .. vim9debug#dap#Str(get(body, 'value', ''))])
  # Re-read the container so the tree shows the adapter's own formatting.
  vim9debug#session#Send('variables', {variablesReference: reference},
    'vim9debug#session#OnRefreshVariables',
    'vim9debug#session#OnExpandError',
    [reference], [vim9debug#dap#Str(reference)])
enddef

legacy def vim9debug#session#OnRefreshVariables(body: dict<any>, reference: number): void
  Bump('variables')
  var variables: any = get(body, 'variables', [])
  if type(variables) != v:t_list
    variables = []
  endif
  vim9debug#variables#SetChildren(vim9debug#dap#Str(reference), variables)
  vim9debug#variables#RenderTree()
enddef

legacy def vim9debug#session#OnSetVariableError(error: dict<any>, reference: number, name: string): void
  Bump('setVariable_errors')
  Fail('setVariable ' .. name .. ': ' .. vim9debug#dap#Str(get(error, 'message', 'failed')))
  vim9debug#ui#Message('setting ' .. name .. ' failed', true)
enddef

legacy def vim9debug#session#SetVariableValue(): bool
  if !get(s_state, 'active', false)
    vim9debug#ui#Message('no active debug session')
    return false
  endif
  var node = vim9debug#variables#NodeAtCursor()
  if empty(node) || get(node, 'kind', '') !=# 'variable'
    vim9debug#ui#Message('place the cursor on a variable in the Variables window')
    return false
  endif
  var reference = str2nr(vim9debug#dap#Str(get(node, 'parent', 0)))
  if reference <= 0
    vim9debug#ui#Message('a scope has no value to set')
    return false
  endif
  var name = vim9debug#dap#Str(get(node, 'name', ''))
  var value = ''
  try
    value = input('New value for ' .. name .. ': ', vim9debug#dap#Str(get(node, 'value', '')))
  catch
    vim9debug#ui#Message('cannot read a new value: ' .. v:exception, true)
    return false
  endtry
  if value == ''
    return false
  endif
  return vim9debug#session#SetVariable(reference, name, value)
enddef

# --------------------------------------------------------------- readMemory

def Base64Decode(data: string): string
  var alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
  var out = ''
  var bits = 0
  var value = 0
  for index in range(len(data))
    var char = strpart(data, index, 1)
    if char ==# '='
      break
    endif
    var digit = stridx(alphabet, char)
    if digit < 0
      continue
    endif
    value = value * 64 + digit
    bits += 6
    while bits >= 8
      bits -= 8
      out ..= nr2char(and(value >> bits, 0xff))
    endwhile
  endfor
  return out
enddef

def HexDump(data: string, address: string): list<string>
  var lines: list<string> = []
  var offset = 0
  while offset < len(data)
    var chunk = strpart(data, offset, 16)
    var hex = ''
    var ascii = ''
    for index in range(len(chunk))
      var byte = strpart(chunk, index, 1)
      var code = char2nr(byte)
      hex ..= printf('%02x ', code)
      ascii ..= code >= 32 && code < 127 ? byte : '.'
    endfor
    if len(chunk) < 16
      hex ..= repeat('   ', 16 - len(chunk))
    endif
    lines->add(printf('%08x  %s %s', offset, hex, ascii))
    offset += 16
  endwhile
  if empty(lines)
    lines->add(address .. '  <no data>')
  endif
  return lines
enddef

legacy def vim9debug#session#ReadMemoryAt(reference: string): bool
  if !get(s_state, 'active', false)
    vim9debug#ui#Message('no active debug session')
    return false
  endif
  if reference == ''
    vim9debug#ui#Message('this value has no memory reference')
    return false
  endif
  vim9debug#session#Send('readMemory',
    {memoryReference: reference, offset: 0, count: 64},
    'vim9debug#session#OnReadMemory',
    'vim9debug#session#OnReadMemoryError',
    [reference], [reference])
  return true
enddef

legacy def vim9debug#session#ReadMemory(): bool
  var node = vim9debug#variables#NodeAtCursor()
  if empty(node) || get(node, 'kind', '') !=# 'variable'
    vim9debug#ui#Message('place the cursor on a variable with a memory reference')
    return false
  endif
  return vim9debug#session#ReadMemoryAt(vim9debug#dap#Str(get(node, 'memory', '')))
enddef

legacy def vim9debug#session#OnReadMemory(body: dict<any>, reference: string): void
  Bump('readMemory')
  var address = vim9debug#dap#Str(get(body, 'address', reference))
  var data = Base64Decode(vim9debug#dap#Str(get(body, 'data', '')))
  var lines = ['readMemory ' .. address] + HexDump(data, address)
  try
    vim9debug#output#Append('Console', lines)
  catch
  endtry
  vim9debug#ui#EvalPopup(lines)
enddef

legacy def vim9debug#session#OnReadMemoryError(error: dict<any>, reference: string): void
  Fail('readMemory ' .. reference .. ': ' .. vim9debug#dap#Str(get(error, 'message', 'failed')))
  vim9debug#ui#Message('readMemory failed', true)
enddef

# ------------------------------------------------------------------- hover

def InvalidateHover(close_popup: bool = true): void
  s_state.hover_epoch = get(s_state, 'hover_epoch', 0) + 1
  s_state.hover_latest = 0
  s_state.hover_token = get(s_state, 'hover_token', 0) + 1
  s_state.hover_context = {}
  if close_popup
    try
      vim9debug#ui#CloseHoverPopup()
    catch
    endtry
  endif
enddef

def HoverSourceCurrent(context: dict<any>): bool
  var bufnr = str2nr(vim9debug#dap#Str(get(context, 'bufnr', 0)))
  var lnum = str2nr(vim9debug#dap#Str(get(context, 'lnum', 0)))
  if bufnr <= 0 || lnum <= 0 || !bufexists(bufnr)
    return false
  endif
  var lines = getbufline(bufnr, lnum)
  if empty(lines)
    return false
  endif
  return lines[0] ==# vim9debug#dap#Str(get(context, 'line_text', ''))
enddef

# balloonexpr is synchronous.  A cached value may be returned immediately
# (without restricting the expression shape); otherwise this only schedules the
# real DAP evaluate and returns [] so Vim never blocks inside balloonexpr.
legacy def vim9debug#session#HoverEvaluate(winnr: number, bufnr: number, lnum: number, text: string): list<string>
  if !get(s_state, 'active', false)
    return []
  endif
  var expression = trim(text)
  if expression == ''
    return []
  endif
  var cached = vim9debug#variables#LookupValue(expression)
  if cached != ''
    return [expression .. ' = ' .. cached]
  endif
  if expression !~# '^[A-Za-z_][A-Za-z0-9_]*$'
    return []
  endif
  if get(s_state, 'phase', '') !=# 'stopped' || str2nr(vim9debug#dap#Str(get(s_state, 'frame_id', 0))) <= 0
    return []
  endif

  s_state.hover_token = get(s_state, 'hover_token', 0) + 1
  var line_text = ''
  var lines = getbufline(bufnr, lnum)
  if !empty(lines)
    line_text = lines[0]
  endif
  s_state.hover_context = {
    token: s_state.hover_token,
    epoch: get(s_state, 'hover_epoch', 0),
    expression: expression,
    winnr: winnr,
    bufnr: bufnr,
    lnum: lnum,
    line_text: line_text,
    frame_id: s_state.frame_id,
  }
  timer_start(0, function('vim9debug#session#HoverTimer'))
  return []
enddef

legacy def vim9debug#session#HoverTimer(timer: number): void
  var context = deepcopy(get(s_state, 'hover_context', {}))
  if empty(context)
    return
  endif
  if get(context, 'epoch', -1) != get(s_state, 'hover_epoch', -2)
    return
  endif
  if !get(s_state, 'active', false) || get(s_state, 'phase', '') !=# 'stopped'
    return
  endif
  if str2nr(vim9debug#dap#Str(get(context, 'frame_id', 0))) != str2nr(vim9debug#dap#Str(get(s_state, 'frame_id', 0)))
    return
  endif
  if !HoverSourceCurrent(context)
    return
  endif
  var expression = vim9debug#dap#Str(get(context, 'expression', ''))
  var args: dict<any> = {
    expression: expression,
    context: 'hover',
    frameId: str2nr(vim9debug#dap#Str(get(context, 'frame_id', 0))),
  }
  var token = str2nr(vim9debug#dap#Str(get(context, 'token', 0)))
  var request_seq = vim9debug#dap#Seq() + 1
  var seq = vim9debug#session#Send('evaluate', args,
    'vim9debug#session#OnHoverResult',
    'vim9debug#session#OnHoverError',
    [token, request_seq], [token, request_seq])
  s_state.hover_latest = seq
enddef

def HoverResponseCurrent(token: number, request_seq: number): bool
  var context = get(s_state, 'hover_context', {})
  if empty(context)
    return false
  endif
  if token != str2nr(vim9debug#dap#Str(get(context, 'token', 0)))
    return false
  endif
  if get(context, 'epoch', -1) != get(s_state, 'hover_epoch', -2)
    return false
  endif
  if !get(s_state, 'active', false) || get(s_state, 'phase', '') !=# 'stopped'
    return false
  endif
  if str2nr(vim9debug#dap#Str(get(context, 'frame_id', 0))) != str2nr(vim9debug#dap#Str(get(s_state, 'frame_id', 0)))
    return false
  endif
  # hover_latest is the sequence number of the most recently sent hover
  # evaluate.  When two zero-delay timers fire for the same logical context,
  # only the response to the newer request may update the popup.
  if request_seq != str2nr(vim9debug#dap#Str(get(s_state, 'hover_latest', 0)))
    return false
  endif
  return HoverSourceCurrent(context)
enddef

legacy def vim9debug#session#OnHoverResult(body: dict<any>, token: number, request_seq: number = 0): void
  if !HoverResponseCurrent(token, request_seq)
    Bump('hover_stale')
    return
  endif
  var context = get(s_state, 'hover_context', {})
  var expression = vim9debug#dap#Str(get(context, 'expression', ''))
  var result = vim9debug#dap#Str(get(body, 'result', get(body, 'value', '')))
  var type_name = vim9debug#dap#Str(get(body, 'type', ''))
  var line = expression .. ' = ' .. result
  if type_name != ''
    line ..= ' (' .. type_name .. ')'
  endif
  vim9debug#ui#HoverPopup([line])
  Bump('hover')
enddef

legacy def vim9debug#session#OnHoverError(error: dict<any>, token: number, request_seq: number = 0): void
  if !HoverResponseCurrent(token, request_seq)
    Bump('hover_stale')
    return
  endif
  Bump('hover_errors')
enddef

# --------------------------------------------------------- session files

def SessionFile(file: string): string
  var path = file
  if path == ''
    path = vim9debug#settings#String('session_file_name', '.vim9debug.session')
  endif
  return fnamemodify(path, ':p')
enddef

legacy def vim9debug#session#WriteSessionFile(file: string = ''): bool
  var path = SessionFile(file)
  var payload = {
    version: '0.1.0',
    adapter: get(s_state, 'adapter', ''),
    breakpoints: vim9debug#breakpoints#Items(),
    watches: vim9debug#variables#WatchExpressions(),
    config: get(s_state, 'active', false) ? s_state.config : {},
  }
  if writefile([json_encode(payload)], path) != 0
    vim9debug#ui#Message('failed to write ' .. path, true)
    return false
  endif
  vim9debug#ui#Message('session file written: ' .. path)
  return true
enddef

legacy def vim9debug#session#ReadSessionFile(file: string = ''): bool
  var path = SessionFile(file)
  if !filereadable(path)
    vim9debug#ui#Message('session file not found: ' .. path, true)
    return false
  endif
  var text = join(readfile(path), "\n")
  if text == ''
    vim9debug#ui#Message('session file is empty: ' .. path, true)
    return false
  endif
  var payload: any = {}
  try
    payload = json_decode(text)
  catch
    vim9debug#ui#Message('invalid session file: ' .. v:exception, true)
    return false
  endtry
  if type(payload) != v:t_dict
    vim9debug#ui#Message('invalid session file: not a JSON object', true)
    return false
  endif

  var breakpoints: any = get(payload, 'breakpoints', [])
  if type(breakpoints) == v:t_list
    vim9debug#breakpoints#SetItems(breakpoints)
    if get(s_state, 'active', false)
      vim9debug#breakpoints#SyncToAdapter()
    endif
  endif
  var watches: any = get(payload, 'watches', [])
  if type(watches) == v:t_list
    vim9debug#variables#SetWatchExpressions(watches)
    if get(s_state, 'active', false)
      EvaluateWatches()
    endif
    vim9debug#variables#RenderWatches()
  endif
  vim9debug#ui#Message('session file read: ' .. path)
  return true
enddef

# ------------------------------------------------------- terminate/stop

legacy def vim9debug#session#Terminate(reason: string): void
  var phase = get(s_state, 'phase', 'idle')
  if phase ==# 'terminated'
    return
  endif
  InvalidateHover()
  s_state.phase = 'terminated'
  Log(['[session] ' .. reason])
  vim9debug#code#ClearPC()
  vim9debug#stack_trace#SetFrames([], -1)
  vim9debug#stack_trace#RenderFrames()
  vim9debug#variables#SetScopes([])
  vim9debug#variables#RenderTree()
  try
    execute 'doautocmd <nomodeline> User Vim9DebugDebugEnded'
  catch
  endtry
  if !JobRunning()
    s_state.job = 0
  endif
enddef

legacy def vim9debug#session#Stop(): bool
  var was_active = get(s_state, 'active', false)
  if !was_active && !HasJob() && !HasChannel()
    vim9debug#ui#Message('no active debug session')
    return false
  endif

  # Best effort: tell the adapter to stop, then close the transport. The
  # response is not awaited, a dead adapter must not block the UI.
  if was_active && get(s_state, 'phase', '') !=# 'terminated'
    vim9debug#session#Send('disconnect', {terminateDebuggee: true}, '', '')
  endif
  vim9debug#session#FlushOutgoing(-1)
  CloseTransport()
  vim9debug#dap#StopTerminalProcesses()
  s_outgoing = []

  InvalidateHover()
  s_state.active = false
  s_state.phase = 'terminated'
  s_state.threads = []
  s_state.frames = []
  s_state.scopes = []
  s_state.frame_id = 0
  s_state.frame_index = -1
  vim9debug#code#ClearPC()
  vim9debug#stack_trace#SetThreads([], 0)
  vim9debug#stack_trace#SetFrames([], -1)
  vim9debug#stack_trace#RenderFrames()
  vim9debug#variables#SetScopes([])
  vim9debug#variables#RenderTree()
  vim9debug#variables#ClearWatchResults()
  vim9debug#variables#RenderWatches()
  Log(['[session ' .. get(s_state, 'id', 0) .. '] stopped'])
  vim9debug#ui#Message('debug session stopped')
  return true
enddef

legacy def vim9debug#session#Restart(): bool
  if empty(get(s_state, 'config', {}))
    vim9debug#ui#Message('no session configuration to restart')
    return false
  endif
  var config = deepcopy(s_state.config)
  vim9debug#session#Stop()
  sleep 100m
  vim9debug#session#Start(config)
  return true
enddef
