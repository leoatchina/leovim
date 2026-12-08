vim9script
# vim9debug: the Debug Adapter Protocol (DAP) engine, pure Vim9 script.
#
# This module owns everything that does not depend on where the bytes come
# from:
#
#   * Content-Length framing (encode + incremental decode). The decoder is a
#     byte-buffer state machine: a frame may arrive split over several reads
#     (half packet) or together with the next frame (coalesced packet).
#   * the request sequence counter and the pending-request table, so a
#     response can be matched to the request that produced it;
#   * response/event/reverse-request routing, including error recovery: a
#     malformed frame, an invalid JSON body, an unsuccessful response or an
#     unknown request_seq never aborts the message pump, it is recorded and
#     surfaced through Error()/Errors() and the "Vim9Debug" output channel.
#
# The transport (stdio via job_start(), TCP via ch_open()) and the session
# lifecycle live in autoload/vim9debug/session.vim; it registers a writer and
# an event handler here. Keeping the two apart makes the framing and the
# request/response bookkeeping unit testable without any process.

const MAX_LOG = 400
const MAX_ERRORS = 100
const MAX_HEADER = 65536
const HEADER_END_CRLF = "\r\n\r\n"
const HEADER_END_LF = "\n\n"

var s_seq = 0
var s_pending: dict<any> = {}
var s_sender = ''
var s_event_handler = ''
var s_log: list<string> = []
var s_errors: list<string> = []
var s_terminal_jobs: list<any> = []
var s_counts: dict<any> = {
  requests: 0,
  responses: 0,
  events: 0,
  reverse_requests: 0,
  malformed: 0,
  request_errors: 0,
}

# ---------------------------------------------------------------- framing

# A stream is the incremental decoder state. `buffer` holds the bytes that do
# not form a complete frame yet.
legacy def vim9debug#dap#NewStream(): dict<any>
  return {
    buffer: '',
    frames: [],
    errors: [],
    complete: 0,
    partial: 0,
  }
enddef

def HeaderEnd(text: string): list<any>
  var crlf = stridx(text, HEADER_END_CRLF)
  var lf = stridx(text, HEADER_END_LF)
  var index = -1
  var width = 0
  if crlf >= 0
    index = crlf
    width = len(HEADER_END_CRLF)
  endif
  # A few adapters are sloppy and only send LF; accept that as a fallback.
  if lf >= 0 && (index < 0 || lf < index)
    index = lf
    width = len(HEADER_END_LF)
  endif
  return [index, width]
enddef

def ParseContentLength(header: string): number
  var length = -1
  for line in split(substitute(header, "\r", '', 'g'), "\n")
    var match = matchlist(line, '\c^\s*Content-Length:\s*\(\d\+\)\s*$')
    if !empty(match)
      length = str2nr(match[1])
    endif
  endfor
  return length
enddef

# Decode JSON without ever throwing: a broken body is a frame the pump skips.
legacy def vim9debug#dap#Decode(text: string): dict<any>
  try
    var value: any = json_decode(text)
    if type(value) == v:t_dict
      return value
    endif
    RecordError('frame body is not a JSON object: ' .. strpart(text, 0, 60))
  catch
    RecordError('invalid JSON body: ' .. v:exception .. ' (' .. strpart(text, 0, 60) .. ')')
  endtry
  return {}
enddef

legacy def vim9debug#dap#Encode(value: any): string
  return json_encode(value)
enddef

# Text for a DAP field. `string()` would quote strings ("'stdio'"), which no
# protocol field wants, so strings pass through unchanged.
legacy def vim9debug#dap#Str(value: any): string
  if type(value) == v:t_string
    return value
  endif
  if type(value) == v:t_none
    return ''
  endif
  return string(value)
enddef

# "Content-Length: N\r\n\r\n<body>" for an arbitrary JSON body.
legacy def vim9debug#dap#Wrap(body: string): string
  return 'Content-Length: ' .. len(body) .. "\r\n\r\n" .. body
enddef

legacy def vim9debug#dap#FrameFor(value: any): string
  return vim9debug#dap#Wrap(json_encode(value))
enddef

# Feed one chunk of raw adapter output. Returns the decoded messages that
# became complete with this chunk; leftovers stay in stream.buffer.
legacy def vim9debug#dap#Feed(stream: dict<any>, chunk: string): list<any>
  var frames: list<any> = []
  if !has_key(stream, 'buffer')
    stream.buffer = ''
    stream.frames = []
    stream.errors = []
    stream.complete = 0
    stream.partial = 0
  endif
  if chunk != ''
    stream.buffer = stream.buffer .. chunk
  endif

  while true
    var ends: list<any> = HeaderEnd(stream.buffer)
    var index: number = ends[0]
    var width: number = ends[1]

    if index < 0
      # Either a header still being received, or endless garbage. Wait for
      # more bytes, but never let the buffer grow without bound.
      if len(stream.buffer) > MAX_HEADER
        RecordError('header without terminator (' .. len(stream.buffer) .. ' bytes)')
        stream.errors->add('header without terminator')
        stream.buffer = ''
      else
        stream.partial += 1
      endif
      break
    endif

    var header = strpart(stream.buffer, 0, index)
    var length = ParseContentLength(header)
    if length < 0
      # Resynchronise: drop the bogus header block and keep going with the
      # rest of the buffer (this is how a stray log line is recovered from).
      RecordError('missing Content-Length: ' .. strpart(header, 0, 120))
      stream.errors->add('missing Content-Length')
      s_counts.malformed += 1
      stream.buffer = strpart(stream.buffer, index + width)
      continue
    endif

    var body_start = index + width
    if len(stream.buffer) < body_start + length
      # Half packet: the body is still in flight.
      stream.partial += 1
      break
    endif

    var body = strpart(stream.buffer, body_start, length)
    stream.buffer = strpart(stream.buffer, body_start + length)
    var message = vim9debug#dap#Decode(body)
    if empty(message)
      stream.errors->add('invalid JSON body')
      s_counts.malformed += 1
      continue
    endif
    stream.complete += 1
    frames->add(message)
  endwhile

  return frames
enddef

# Convenience for tests/tools: decode a chunk with a throw-away stream.
legacy def vim9debug#dap#Parse(chunk: string): list<any>
  return vim9debug#dap#Feed(vim9debug#dap#NewStream(), chunk)
enddef

# ------------------------------------------------------- requests/responses

legacy def vim9debug#dap#NextSeq(): number
  s_seq += 1
  return s_seq
enddef

legacy def vim9debug#dap#Seq(): number
  return s_seq
enddef

# Register the transport writer: a function name (or Funcref) taking the raw
# payload to send to the adapter.
legacy def vim9debug#dap#SetSender(writer: string): void
  s_sender = writer
enddef

legacy def vim9debug#dap#Sender(): string
  return s_sender
enddef

# Register the function that receives (event_name, body) for adapter events.
legacy def vim9debug#dap#SetEventHandler(handler: string): void
  s_event_handler = handler
enddef

legacy def vim9debug#dap#NewRequest(command: string, args: dict<any> = {}): dict<any>
  return {
    seq: vim9debug#dap#NextSeq(),
    type: 'request',
    command: command,
    arguments: args,
  }
enddef

# Resolve a callback supplied as a string.  Vim9 script looks up unqualified
# names in the current script scope only, while tests and user configuration
# conventionally pass global legacy functions as plain strings ("MyCallback").
# Prefix those with g: explicitly; autoload/s:/lambda names are left untouched.
def ResolveCallback(handler: any): any
  if type(handler) == v:t_func
    return handler
  endif
  if type(handler) != v:t_string || handler == ''
    return ''
  endif
  var name = handler
  if name =~# '^[A-Z][A-Za-z0-9_]*$'
    # In Vim9 scope exists('*Name') deliberately excludes global legacy
    # functions; the callable name is the explicitly prefixed g:Name.
    name = 'g:' .. name
  endif
  try
    return function(name)
  catch
    return ''
  endtry
enddef

def Invoke(handler: any, args: list<any>): void
  var fn = ResolveCallback(handler)
  if type(fn) == v:t_string
    return
  endif
  try
    call(fn, args)
  catch
    # A failing callback must not desynchronise the message pump.
    RecordError('handler failed: ' .. v:exception)
  endtry
enddef

def Transmit(payload: string): void
  if s_sender == ''
    RecordError('no transport writer registered; dropping ' .. strpart(payload, 0, 24))
    return
  endif
  var writer = ResolveCallback(s_sender)
  if type(writer) == v:t_string
    RecordError('transport writer is not callable: ' .. s_sender)
    return
  endif
  try
    call(writer, [payload])
  catch
    RecordError('transport write failed: ' .. v:exception)
  endtry
enddef

# Send a request and remember who wants the response. `callback` is called
# with (body, extra_args...) on success, `error_callback` with
# (error_dict, extra_args...) on failure.
legacy def vim9debug#dap#SendRequest(command: string, args: dict<any> = {}, callback: any = '', error_callback: any = '', callback_args: list<any> = [], error_args: list<any> = []): number
  var request = vim9debug#dap#NewRequest(command, args)
  var seq: number = request.seq
  s_pending[vim9debug#dap#Str(seq)] = {
    command: command,
    callback: callback,
    error_callback: error_callback,
    callback_args: copy(callback_args),
    error_args: copy(error_args),
  }
  s_counts.requests += 1
  vim9debug#dap#Log('--> ' .. command .. ' (seq ' .. seq .. ')')
  Transmit(vim9debug#dap#FrameFor(request))
  return seq
enddef

# Drop a pending request without invoking its callbacks (used on teardown).
legacy def vim9debug#dap#Forget(seq: number): bool
  var key = vim9debug#dap#Str(seq)
  if !has_key(s_pending, key)
    return false
  endif
  remove(s_pending, key)
  return true
enddef

legacy def vim9debug#dap#Pending(): list<string>
  return sort(keys(s_pending))
enddef

legacy def vim9debug#dap#PendingCount(): number
  return len(s_pending)
enddef

# ------------------------------------------------------------- dispatching

def HandleResponse(message: dict<any>): bool
  var key = vim9debug#dap#Str(get(message, 'request_seq', -1))
  var pending: dict<any> = get(s_pending, key, {})
  if !empty(pending)
    remove(s_pending, key)
  endif

  if empty(pending)
    RecordError('response for unknown request_seq ' .. key)
    return false
  endif

  var command = vim9debug#dap#Str(get(message, 'command', get(pending, 'command', '')))
  var raw = get(message, 'success', false)
  var success = false
  if type(raw) == v:t_bool
    success = raw
  elseif type(raw) == v:t_number
    success = raw != 0
  endif

  var body: any = get(message, 'body', {})

  if success
    vim9debug#dap#Log('<-- response ' .. command .. ' (seq ' .. key .. ')')
    Invoke(get(pending, 'callback', ''), [body] + get(pending, 'callback_args', []))
    return true
  endif

  var error: dict<any> = {}
  if type(body) == v:t_dict && has_key(body, 'error') && type(body.error) == v:t_dict
    error = body.error
  endif
  var detail = vim9debug#dap#Str(get(error, 'message', get(message, 'message', 'request failed')))
  s_counts.request_errors += 1
  RecordError(command .. ' failed: ' .. detail)
  vim9debug#dap#Log('!! response ' .. command .. ' failed: ' .. detail)
  Invoke(get(pending, 'error_callback', ''), [error] + get(pending, 'error_args', []))
  return false
enddef

# Start the process requested by a runInTerminal reverse request.  This is a
# deliberately small managed-process implementation rather than a full terminal
# emulator: stdout/stderr are detached, but the debuggee lifetime is owned by a
# Vim job and every job is stopped when the protocol engine is reset.
def StartTerminalProcess(arguments: dict<any>): dict<any>
  var raw_args: any = get(arguments, 'args', [])
  var command: list<string> = []
  if type(raw_args) == v:t_string
    command = [raw_args]
  elseif type(raw_args) == v:t_list
    for item in raw_args
      command->add(vim9debug#dap#Str(item))
    endfor
  endif
  if empty(command) || command[0] == ''
    return {ok: false, error: 'runInTerminal has no command args', process: -1}
  endif

  var options: dict<any> = {
    in_io: 'null',
    out_io: 'null',
    err_io: 'null',
  }
  var cwd = vim9debug#dap#Str(get(arguments, 'cwd', ''))
  if cwd != ''
    options.cwd = cwd
  endif
  var env = get(arguments, 'env', {})
  if type(env) == v:t_dict && !empty(env)
    var converted: dict<string> = {}
    for [key, value] in items(env)
      converted[key] = vim9debug#dap#Str(value)
    endfor
    options.env = converted
  endif

  var job: any = 0
  try
    job = job_start(command, options)
  catch
    return {ok: false, error: 'runInTerminal failed: ' .. v:exception, process: -1}
  endtry
  if job_status(job) !=# 'run'
    return {ok: false, error: 'runInTerminal process failed to start', process: -1}
  endif
  s_terminal_jobs->add(job)
  var pid = -1
  try
    pid = job_info(job).process
  catch
    pid = -1
  endtry
  return {ok: true, error: '', process: pid}
enddef

# Adapters may ask the client to do something (runInTerminal, startDebugging).
# runInTerminal is answered with a bounded managed-process implementation;
# startDebugging and richer reverse requests receive an explicit failure
# instead of being left unanswered.
def HandleReverseRequest(message: dict<any>): bool
  var command = vim9debug#dap#Str(get(message, 'command', ''))
  var request_seq = get(message, 'seq', 0)
  s_counts.reverse_requests += 1
  vim9debug#dap#Log('<-- reverse request ' .. command .. ' (seq ' .. vim9debug#dap#Str(request_seq) .. ')')

  var success = false
  var response_body: dict<any> = {}
  var error_message = 'vim9debug does not support the ' .. command .. ' request'
  if command ==# 'runInTerminal'
    var arguments = get(message, 'arguments', {})
    var started = StartTerminalProcess(type(arguments) == v:t_dict ? arguments : {})
    success = started.ok
    if success
      response_body = {processId: started.process}
      error_message = ''
    else
      error_message = started.error
    endif
  elseif command ==# 'startDebugging'
    error_message = 'vim9debug does not support nested debug sessions'
  endif

  var response: dict<any> = {
    seq: vim9debug#dap#NextSeq(),
    type: 'response',
    request_seq: request_seq,
    success: success,
    command: command,
  }
  if success
    response.body = response_body
  else
    response.message = error_message
  endif
  Transmit(vim9debug#dap#FrameFor(response))
  Invoke(s_event_handler, ['reverseRequest', {
    command: command,
    seq: request_seq,
    success: success,
    message: error_message,
  }])
  return true
enddef

# Route one decoded DAP message. Returns true when it was understood.
legacy def vim9debug#dap#HandleMessage(message: dict<any>): bool
  if type(message) != v:t_dict
    s_counts.malformed += 1
    RecordError('message is not a dict: ' .. vim9debug#dap#Str(type(message)))
    return false
  endif
  var kind = vim9debug#dap#Str(get(message, 'type', ''))
  if kind ==# 'response'
    s_counts.responses += 1
    return HandleResponse(message)
  elseif kind ==# 'event'
    s_counts.events += 1
    var name = vim9debug#dap#Str(get(message, 'event', ''))
    vim9debug#dap#Log('<-- event ' .. name)
    Invoke(s_event_handler, [name, get(message, 'body', {})])
    return true
  elseif kind ==# 'request'
    return HandleReverseRequest(message)
  endif
  s_counts.malformed += 1
  RecordError('unknown message type: ' .. vim9debug#dap#Str(kind))
  return false
enddef

# ------------------------------------------------------------------ log/errors

def RecordError(text: string): void
  s_errors->add(text)
  if len(s_errors) > MAX_ERRORS
    s_errors = s_errors[len(s_errors) - MAX_ERRORS :]
  endif
  vim9debug#dap#Log('!! ' .. text)
enddef

legacy def vim9debug#dap#Log(line: string): void
  s_log->add(line)
  if len(s_log) > MAX_LOG
    s_log = s_log[len(s_log) - MAX_LOG :]
  endif
enddef

legacy def vim9debug#dap#LogLines(): list<string>
  return copy(s_log)
enddef

legacy def vim9debug#dap#Errors(): list<string>
  return copy(s_errors)
enddef

legacy def vim9debug#dap#LastError(): string
  return empty(s_errors) ? '' : s_errors[-1]
enddef

legacy def vim9debug#dap#Counts(): dict<any>
  return copy(s_counts)
enddef

legacy def vim9debug#dap#StopTerminalProcesses(): number
  var stopped = 0
  for terminal_job in s_terminal_jobs
    if type(terminal_job) == v:t_job && job_status(terminal_job) ==# 'run'
      silent! job_stop(terminal_job, 'term')
      stopped += 1
    endif
  endfor
  s_terminal_jobs = []
  return stopped
enddef

legacy def vim9debug#dap#Reset(): void
  # Pending requests of a previous session must not fire into a new one.
  vim9debug#dap#StopTerminalProcesses()
  s_pending = {}
  s_seq = 0
  s_sender = ''
  s_event_handler = ''
  s_log = []
  s_errors = []
  s_counts = {
    requests: 0,
    responses: 0,
    events: 0,
    reverse_requests: 0,
    malformed: 0,
    request_errors: 0,
  }
enddef

# ------------------------------------------------------------ public facade
#
# The Vim9Debug* commands dispatch through vim9debug#Dispatch(), which probes
# vim9debug#dap#<Name> first. These entry points delegate to the session (the
# owner of the transport) and stay harmless when no session is running.

legacy def vim9debug#dap#Start(config: dict<any> = {}): dict<any>
  return vim9debug#session#Start(config)
enddef

legacy def vim9debug#dap#IsActive(): bool
  return vim9debug#session#IsActive()
enddef

legacy def vim9debug#dap#Stop(): bool
  return vim9debug#session#Stop()
enddef

legacy def vim9debug#dap#Continue(): bool
  return vim9debug#session#Continue()
enddef

legacy def vim9debug#dap#Pause(): bool
  return vim9debug#session#Pause()
enddef

legacy def vim9debug#dap#StepOver(): bool
  return vim9debug#session#StepOver()
enddef

legacy def vim9debug#dap#StepInto(): bool
  return vim9debug#session#StepInto()
enddef

legacy def vim9debug#dap#StepOut(): bool
  return vim9debug#session#StepOut()
enddef

legacy def vim9debug#dap#Restart(): bool
  return vim9debug#session#Restart()
enddef

legacy def vim9debug#dap#Evaluate(expression: string): number
  return vim9debug#session#Evaluate(expression)
enddef

legacy def vim9debug#dap#AddWatch(expression: string): bool
  return vim9debug#session#AddWatch(expression)
enddef

legacy def vim9debug#dap#RemoveWatch(expression: string): bool
  return vim9debug#session#RemoveWatch(expression)
enddef

legacy def vim9debug#dap#ExpandVariable(): bool
  return vim9debug#session#ExpandVariable()
enddef

legacy def vim9debug#dap#SetVariableValue(): bool
  return vim9debug#session#SetVariableValue()
enddef

legacy def vim9debug#dap#ReadMemory(): bool
  return vim9debug#session#ReadMemory()
enddef

legacy def vim9debug#dap#JumpToFrame(lnum: number): bool
  return vim9debug#session#JumpToFrame(lnum)
enddef

legacy def vim9debug#dap#HoverEvaluate(winnr: number, bufnr: number, lnum: number, text: string): list<string>
  return vim9debug#session#HoverEvaluate(winnr, bufnr, lnum, text)
enddef

legacy def vim9debug#dap#WriteSessionFile(file: string = ''): bool
  return vim9debug#session#WriteSessionFile(file)
enddef

legacy def vim9debug#dap#ReadSessionFile(file: string = ''): bool
  return vim9debug#session#ReadSessionFile(file)
enddef
