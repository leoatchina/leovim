" vim9debug: behaviour tests for the DAP engine and the variable hooks.
"
" Run with:
"   vim --clean -Nu NONE -Es \
"     -c 'set rtp+=/mnt/users/leo/projects/vim9debug/vim9debug' \
"     -c 'runtime plugin/vim9debug.vim' \
"     -S /mnt/users/leo/projects/vim9debug/vim9debug/tests/test_dap_and_hooks.vim \
"     -c 'qall!'
"
" Covers:
"   * Content-Length framing: half packets, coalesced packets, malformed
"     headers and invalid JSON bodies (error recovery)
"   * request seq / pending table / response matching / failed responses
"   * reverse request (runInTerminal) answered instead of ignored
"   * the hook chain stopped -> threads -> stackTrace -> scopes -> variables
"     rendered into Variables / StackTrace / Code / Output
"   * watches (evaluate), setVariable, expand, readMemory, output events
"   * the TCP raw transport next to the stdio one
"
" Vim in -Es mode records assert failures in v:errors without setting the exit
" code, so this script explicitly cquit 1 when anything failed.

let s:root = fnamemodify(expand('<sfile>:p'), ':h:h')
if !exists('g:vim9debug_loaded')
  execute 'set runtimepath^=' . fnameescape(s:root)
  runtime plugin/vim9debug.vim
endif

try
  call vim9debug#session#Info()
catch
  call writefile(['FAIL: the DAP layer could not be loaded from ' . s:root
        \ . ': ' . v:exception], '/tmp/vim9debug-test_dap.errors')
  cquit 1
endtry

let s:python = exepath('python3')
let s:mock = s:root . '/tests/mock_dap_server.py'
if s:python == '' || !filereadable(s:mock)
  call writefile(['FAIL: python3 or the mock DAP server is missing'], 
        \ '/tmp/vim9debug-test_dap.errors')
  cquit 1
endif

function! s:WaitFor(expression, timeout) abort
  let l:start = reltime()
  while reltimefloat(reltime(l:start)) < a:timeout
    if eval(a:expression)
      return 1
    endif
    sleep 20m
  endwhile
  return eval(a:expression)
endfunction

function! s:Joined(lines) abort
  return join(a:lines, "\n")
endfunction

function! s:HasLine(lines, pattern) abort
  for l:line in a:lines
    if l:line =~# a:pattern
      return 1
    endif
  endfor
  return 0
endfunction

function! s:WaitForLine(pattern, timeout, ...) abort
  let l:start = reltime()
  let l:kind = a:0 > 0 ? a:1 : 'variables'
  while reltimefloat(reltime(l:start)) < a:timeout
    let l:lines = l:kind ==# 'watches'
          \ ? vim9debug#variables#Contents('watches')
          \ : vim9debug#variables#Lines()
    if s:HasLine(l:lines, a:pattern)
      return 1
    endif
    sleep 20m
  endwhile
  return 0
endfunction

function! s:WaitForOutput(category, pattern, timeout) abort
  let l:start = reltime()
  while reltimefloat(reltime(l:start)) < a:timeout
    if s:HasLine(vim9debug#output#Contents(a:category), a:pattern)
      return 1
    endif
    sleep 20m
  endwhile
  return 0
endfunction

function! s:SignCount(file, group) abort
  let l:places = sign_getplaced(a:file, {'group': a:group})
  return empty(l:places) ? 0 : len(l:places[0].signs)
endfunction

function! s:BufferLines(bufnr) abort
  return a:bufnr > 0 && bufexists(a:bufnr) ? getbufline(a:bufnr, 1, '$') : []
endfunction

" ---------------------------------------------------------------------------
" 1. Content-Length framing: encode/decode, half and coalesced packets
" ---------------------------------------------------------------------------
let s:stream = vim9debug#dap#NewStream()
let s:one = vim9debug#dap#Wrap('{"type":"event","event":"one"}')
let s:two = vim9debug#dap#Wrap('{"type":"event","event":"two"}')

call assert_match('^Content-Length: \d\+\r\n\r\n', s:one)
call assert_equal(0, len(vim9debug#dap#Feed(s:stream, strpart(s:one, 0, 7))))
call assert_equal(0, len(vim9debug#dap#Feed(s:stream, strpart(s:one, 7, 10))))
let s:frames = vim9debug#dap#Feed(s:stream, strpart(s:one, 17))
call assert_equal(1, len(s:frames))
call assert_equal('one', s:frames[0].event)

" Two complete frames in a single chunk (coalesced packets).
let s:frames = vim9debug#dap#Feed(s:stream, s:two . s:two)
call assert_equal(2, len(s:frames))
call assert_equal('two', s:frames[0].event)
call assert_equal('two', s:frames[1].event)

" Half body: the length says more than what arrived.
let s:stream2 = vim9debug#dap#NewStream()
call assert_equal(0, len(vim9debug#dap#Feed(s:stream2, strpart(s:two, 0, len(s:two) - 5))))
call assert_equal(1, len(vim9debug#dap#Feed(s:stream2, strpart(s:two, len(s:two) - 5))))

" A stray log line before a valid frame is skipped (resynchronisation).
let s:stream3 = vim9debug#dap#NewStream()
call assert_equal(0, len(vim9debug#dap#Feed(s:stream3, "stray adapter log\r\n\r\n")))
call assert_equal(1, len(vim9debug#dap#Feed(s:stream3, s:one)))
call assert_true(len(s:stream3.errors) >= 1)

" Invalid JSON body is dropped without losing the next frame.
let s:stream4 = vim9debug#dap#NewStream()
let s:broken = vim9debug#dap#Wrap('{not json')
call assert_equal(1, len(vim9debug#dap#Feed(s:stream4, s:broken . s:two)))
call assert_equal(0, len(vim9debug#dap#Feed(s:stream4, '')))
call assert_true(len(s:stream4.errors) >= 1)

" ---------------------------------------------------------------------------
" 2. seq / pending table / response routing / error recovery
" ---------------------------------------------------------------------------
let g:v9_payloads = []
function! V9Writer(payload) abort
  call add(g:v9_payloads, a:payload)
endfunction
let g:v9_response = {}
let g:v9_error = {}
function! V9Callback(body) abort
  let g:v9_response = a:body
endfunction
function! V9ErrorCallback(error) abort
  let g:v9_error = a:error
endfunction

call vim9debug#dap#Reset()
call vim9debug#dap#SetSender('V9Writer')

let s:seq = vim9debug#dap#SendRequest('threads', {}, 'V9Callback', 'V9ErrorCallback')
call assert_equal(1, s:seq)
call assert_equal(1, len(g:v9_payloads))
call assert_match('^Content-Length: \d\+\r\n\r\n', g:v9_payloads[0])
call assert_equal(1, vim9debug#dap#PendingCount())

call assert_true(vim9debug#dap#HandleMessage({'type': 'response', 'request_seq': s:seq,
      \ 'command': 'threads', 'success': v:true, 'body': {'threads': []}}))
call assert_equal({'threads': []}, g:v9_response)
call assert_equal(0, vim9debug#dap#PendingCount())

" A failed response reaches the error callback, does not throw, and the
" engine keeps working.
let s:seq2 = vim9debug#dap#SendRequest('evaluate', {'expression': 'boom'},
      \ 'V9Callback', 'V9ErrorCallback')
call assert_false(vim9debug#dap#HandleMessage({'type': 'response',
      \ 'request_seq': s:seq2, 'command': 'evaluate', 'success': v:false,
      \ 'body': {'error': {'id': 1, 'message': 'nope'}}}))
call assert_equal('nope', get(g:v9_error, 'message', ''))
call assert_equal(0, vim9debug#dap#PendingCount())

" Unknown request_seq / unknown type are ignored, not fatal.
call assert_false(vim9debug#dap#HandleMessage({'type': 'response', 'request_seq': 999,
      \ 'command': 'ghost', 'success': v:true}))
call assert_false(vim9debug#dap#HandleMessage({'type': 'nonsense'}))

" Reverse request: answered with success=false instead of being ignored.
let g:v9_payloads = []
call vim9debug#dap#HandleMessage({'type': 'request', 'seq': 77,
      \ 'command': 'runInTerminal', 'arguments': {}})
let s:reply = substitute(join(g:v9_payloads, ''), ' ', '', 'g')
call assert_match('"request_seq":77', s:reply)
call assert_match('"success":false', s:reply)
call assert_match('runInTerminal', s:reply)
call assert_equal(1, get(vim9debug#dap#Counts(), 'reverse_requests', 0))
call vim9debug#dap#Reset()

" ---------------------------------------------------------------------------
" 3. session over stdio: initialize -> launch -> configured -> stopped
" ---------------------------------------------------------------------------
let s:source = tempname() . '.py'
call writefile(map(range(1, 30), '"line " . v:val . " of the mock program"'), s:source)
let s:trace = tempname()
call assert_true(!empty(vim9debug#breakpoints#Add(s:source, 10, 'start')))
let s:config = {
      \ 'adapter': 'mock',
      \ 'transport': 'stdio',
      \ 'request': 'launch',
      \ 'launch': {'program': s:source},
      \ 'command': [s:python, s:mock, '--split', '--coalesce',
      \             '--reverse-request', '--source', s:source,
      \             '--trace', s:trace],
      \ }
call vim9debug#session#Start(s:config)
call assert_true(vim9debug#session#IsActive())
call assert_true(s:WaitFor("vim9debug#session#Phase() ==# 'stopped'", 20),
      \ 'session did not reach the stopped phase: ' . vim9debug#session#Phase())

call assert_true(s:WaitFor("get(vim9debug#session#Hooks(), 'variables', 0) >= 2", 20),
      \ 'variables hook did not run: ' . string(vim9debug#session#Hooks()))

" Hook chain counters: threads, stackTrace, scopes and variables all ran.
let s:hooks = vim9debug#session#Hooks()
call assert_true(get(s:hooks, 'threads', 0) >= 1, 'threads hook')
call assert_true(get(s:hooks, 'stackTrace', 0) >= 1, 'stackTrace hook')
call assert_true(get(s:hooks, 'scopes', 0) >= 1, 'scopes hook')
call assert_true(get(s:hooks, 'variables', 0) >= 2, 'variables hook')
call assert_true(get(s:hooks, 'output', 0) >= 1, 'output hook')

" Threads + frames are rendered in the StackTrace window.
let s:frames = vim9debug#stack_trace#Frames()
call assert_equal(2, len(s:frames))
call assert_equal(0, vim9debug#stack_trace#Current())
let s:stack = vim9debug#stack_trace#Contents()
call assert_true(s:HasLine(s:stack, '^> #0 main'), s:Joined(s:stack))
call assert_true(s:HasLine(s:stack, '#1 inner'), s:Joined(s:stack))
call assert_true(s:HasLine(s:stack, 'Threads:'), 'thread list')
call assert_true(s:HasLine(s:stack, 'worker'), 'worker thread')

" The program counter follows the top frame.
call assert_equal(fnamemodify(s:source, ':p'), vim9debug#code#PCFile())
call assert_equal(10, vim9debug#code#PCLine())
call assert_equal(1, s:SignCount(s:source, 'Vim9DebugCode'))

" Variables tree: scopes plus their values.
let s:vars = vim9debug#variables#Lines()
call assert_true(s:HasLine(s:vars, '^Locals$'), s:Joined(s:vars))
call assert_true(s:HasLine(s:vars, '^Globals (expensive)$'), s:Joined(s:vars))
call assert_true(s:HasLine(s:vars, '  x (int) = 1'), s:Joined(s:vars))
call assert_true(s:HasLine(s:vars, '^  + arr (list) ='), s:Joined(s:vars))
call assert_equal(2, len(vim9debug#variables#Scopes()))

" Adapter output events land in the right Output tab.
let s:console = vim9debug#output#Contents('Console')
call assert_true(s:HasLine(s:console, 'mock console ready'), s:Joined(s:console))
call assert_true(s:HasLine(s:console, 'hello from stdout'), s:Joined(s:console))
let s:stderr = vim9debug#output#Contents('stderr')
call assert_true(s:HasLine(s:stderr, 'warning from stderr'), s:Joined(s:stderr))

" Breakpoint sync happened during configurationDone, and the reverse request
" from the adapter was answered.
let s:log = vim9debug#output#Contents('Vim9Debug')
call assert_true(s:HasLine(s:log, 'adapter initialized'), s:Joined(s:log))
call assert_true(s:HasLine(s:log, 'configuration done'), s:Joined(s:log))
let s:trace_text = join(readfile(s:trace), "\n")
call assert_match('"setBreakpoints"', s:trace_text)
call assert_match('"setExceptionBreakpoints"', s:trace_text)
call assert_match('"configurationDone"', s:trace_text)
call assert_match('"command": "runInTerminal"', s:trace_text)
call assert_match('"success": false', s:trace_text)

" ---------------------------------------------------------------------------
" 4. expand a variable (+arr) -> variables hook with the child values
" ---------------------------------------------------------------------------
call vim9debug#ui#Focus('variables')
let s:arr_lnum = 0
let s:lines = vim9debug#variables#Lines()
for s:index in range(1, len(s:lines))
  if s:lines[s:index - 1] =~# '+ arr'
    let s:arr_lnum = s:index
  endif
endfor
call assert_true(s:arr_lnum > 0, 'arr is not in the variables tree')
call cursor(s:arr_lnum, 1)
call assert_true(vim9debug#session#ExpandVariable())
call assert_true(s:WaitForLine('= 20', 10), s:Joined(vim9debug#variables#Lines()))
call assert_true(s:HasLine(vim9debug#variables#Lines(), '^  - arr'), 'expanded marker')
call assert_equal(2000, vim9debug#variables#Nodes()[s:arr_lnum - 1].ref)

" Collapse again: the cached children disappear but stay cached.
call cursor(s:arr_lnum, 1)
call assert_true(vim9debug#session#ExpandVariable())
call assert_true(s:HasLine(vim9debug#variables#Lines(), '^  + arr'), 'collapsed marker')

" ---------------------------------------------------------------------------
" 5. watches: evaluate the expression and render "x = 1 (int)"
" ---------------------------------------------------------------------------
let s:watch_session_id = vim9debug#session#Info().id
call assert_true(vim9debug#session#AddWatch('x'))
let s:watch_x_seq = vim9debug#dap#Seq()
call assert_true(s:WaitForLine('^x = 1 (int)$', 10, 'watches'),
      \ s:Joined(vim9debug#variables#Contents('watches')))
call assert_true(s:HasLine(vim9debug#variables#Contents('watches'), '^x = 1 (int)$'))
call assert_equal(['x'], vim9debug#variables#WatchExpressions())

" Responses for an older evaluate request must not overwrite the live watch,
" even when session, epoch and expression generation still match.
let s:watch_info = vim9debug#session#Info()
let s:watch_x_gen = get(s:watch_info.watch_generations, 'x', 0)
let s:watch_x_epoch = s:watch_info.watch_epoch
let s:before_stale = get(vim9debug#session#Hooks(), 'watch_stale', 0)
call vim9debug#session#OnWatchResult({'result': 'old', 'type': 'int'},
      \ 'x', s:watch_x_gen, s:watch_session_id, s:watch_x_epoch,
      \ s:watch_x_seq - 1)
call assert_equal(s:before_stale + 1, get(vim9debug#session#Hooks(), 'watch_stale', 0))
call vim9debug#session#OnWatchError({'message': 'late failure'},
      \ 'x', s:watch_x_gen, s:watch_session_id, s:watch_x_epoch,
      \ s:watch_x_seq - 1)
call assert_equal(s:before_stale + 2, get(vim9debug#session#Hooks(), 'watch_stale', 0))
call assert_true(s:HasLine(vim9debug#variables#Contents('watches'), '^x = 1 (int)$'),
      \ 'stale watch response overwrote the live result')

" Watch results with a variablesReference form an expandable tree.
call assert_true(vim9debug#session#AddWatch('arr'))
call assert_true(s:WaitForLine('^+ arr = \[10, 20, 30\] (list)$', 10, 'watches'),
      \ s:Joined(vim9debug#variables#Contents('watches')))
call vim9debug#ui#Focus('watches')
let s:watch_arr_lnum = 0
for s:index in range(1, len(vim9debug#variables#Contents('watches')))
  if vim9debug#variables#Contents('watches')[s:index - 1] =~# '^+ arr'
    let s:watch_arr_lnum = s:index
  endif
endfor
call assert_true(s:watch_arr_lnum > 0, 'arr watch root not rendered')
call cursor(s:watch_arr_lnum, 1)
call assert_true(vim9debug#session#ExpandVariable())
call assert_true(s:WaitForLine('= 20', 10, 'watches'),
      \ s:Joined(vim9debug#variables#Contents('watches')))
call assert_true(s:HasLine(vim9debug#variables#Contents('watches'), '^- arr'),
      \ 'expanded arr watch marker')

" Only the root watch node may be deleted; child nodes and the prompt reject.
let s:watch_child_lnum = 0
for s:index in range(1, len(vim9debug#variables#Contents('watches')))
  if vim9debug#variables#Contents('watches')[s:index - 1] =~# '= 20'
    let s:watch_child_lnum = s:index
  endif
endfor
call assert_true(s:watch_child_lnum > 0)
call cursor(s:watch_child_lnum, 1)
call assert_false(vim9debug#DeleteWatch())
call cursor(s:watch_arr_lnum, 1)
let s:before_stale = get(vim9debug#session#Hooks(), 'watch_stale', 0)
call assert_true(vim9debug#DeleteWatch())
call assert_equal(['x'], vim9debug#variables#WatchExpressions())
call assert_true(!s:HasLine(vim9debug#variables#Contents('watches'), 'arr'),
      \ 'deleted arr watch is still rendered')
call assert_equal({}, vim9debug#variables#WatchResult('arr'))

" A late response for the deleted generation is ignored and accounted for.
call vim9debug#session#OnWatchResult({'result': 'stale', 'type': 'bad'},
      \ 'arr', 1, 999999, -1)
call assert_equal(s:before_stale + 1, get(vim9debug#session#Hooks(), 'watch_stale', 0))
call assert_equal({}, vim9debug#variables#WatchResult('arr'))

" Session files persist only live watch expressions, never deleted ones.
let s:session_file = tempname()
call assert_true(vim9debug#session#WriteSessionFile(s:session_file))
let s:session_payload = json_decode(join(readfile(s:session_file), "\n"))
call assert_equal(['x'], get(s:session_payload, 'watches', []))
call delete(s:session_file)

" Re-adding the same expression creates a fresh logical watch.
call assert_true(vim9debug#session#AddWatch('arr'))
call assert_true(s:WaitForLine('arr = \[10, 20, 30\]', 10, 'watches'),
      \ s:Joined(vim9debug#variables#Contents('watches')))
call assert_true(vim9debug#session#RemoveWatch('arr'))
call assert_equal(['x'], vim9debug#variables#WatchExpressions())

" Asynchronous hover evaluation: the balloon expression itself stays empty,
" while the timer-driven DAP evaluate opens the independent hover popup.
let s:hover_buf = bufnr(s:source)
call assert_true(s:hover_buf > 0)
call assert_equal([], vim9debug#session#HoverEvaluate(1, s:hover_buf, 10, 'zz'))
call assert_true(s:WaitFor("get(vim9debug#session#Hooks(), 'hover', 0) >= 1", 10),
      \ 'hover evaluate did not complete')
call assert_true(vim9debug#ui#HoverPopupId() > 0)
let s:trace_text = join(readfile(s:trace), "\n")
call assert_match('"context": "hover"', s:trace_text)
call assert_equal(0, vim9debug#ui#EvalPopupId())
let s:hover_info = vim9debug#session#Info()
let s:hover_token = s:hover_info.hover_token
let s:hover_seq = s:hover_info.hover_latest
call assert_true(s:hover_token > 0)
call assert_true(s:hover_seq > 0)
let s:hover_stale = get(vim9debug#session#Hooks(), 'hover_stale', 0)
call vim9debug#session#OnHoverResult({'result': 'stale'}, 999999)
call assert_equal(s:hover_stale + 1, get(vim9debug#session#Hooks(), 'hover_stale', 0))
call vim9debug#ui#CloseHoverPopup()

" Newest hover request wins: the same token with an older request sequence is
" stale and must not reopen the independent hover popup.
call vim9debug#session#OnHoverResult({'result': 'old', 'type': 'expr'},
      \ s:hover_token, s:hover_seq - 1)
call assert_equal(s:hover_stale + 2, get(vim9debug#session#Hooks(), 'hover_stale', 0))
call assert_equal(0, vim9debug#ui#HoverPopupId())

" Editing the source line invalidates the captured hover context even for the
" newest request sequence.
let s:hover_original = getbufline(s:hover_buf, 10)[0]
call setbufvar(s:hover_buf, '&modifiable', 1)
call setbufline(s:hover_buf, 10, s:hover_original . ' ')
call vim9debug#session#OnHoverResult({'result': 'late', 'type': 'expr'},
      \ s:hover_token, s:hover_seq)
call assert_equal(s:hover_stale + 3, get(vim9debug#session#Hooks(), 'hover_stale', 0))
call assert_equal(0, vim9debug#ui#HoverPopupId())
call setbufline(s:hover_buf, 10, s:hover_original)

" ---------------------------------------------------------------------------
" 6. setVariable: the adapter is asked and the tree is refreshed
" ---------------------------------------------------------------------------
call assert_true(vim9debug#session#SetVariable(1000, 'x', '99'))
call assert_true(s:WaitForLine('x (int) = 99', 10), s:Joined(vim9debug#variables#Lines()))
call assert_true(get(vim9debug#session#Hooks(), 'setVariable', 0) >= 1)
let s:trace_text = join(readfile(s:trace), "\n")
call assert_match('"setVariable"', s:trace_text)

" ---------------------------------------------------------------------------
" 7. evaluate: popup plus the plugin log
" ---------------------------------------------------------------------------
call assert_true(vim9debug#session#Evaluate('1 + 1') > 0)
call assert_true(s:WaitForOutput('Vim9Debug', 'eval 1 + 1 = 2', 10),
      \ s:Joined(vim9debug#output#Contents('Vim9Debug')))
call vim9debug#ui#CloseEvalPopup()

" A failing evaluate keeps the session alive (error recovery).
call vim9debug#session#Evaluate('boom')
call assert_true(s:WaitForOutput('Vim9Debug', 'boom failed on purpose', 10),
      \ s:Joined(vim9debug#output#Contents('Vim9Debug')))
call assert_true(vim9debug#session#IsActive())
call assert_equal('stopped', vim9debug#session#Phase())
call vim9debug#ui#CloseEvalPopup()

" ---------------------------------------------------------------------------
" 8. readMemory: base64 data decoded into a hexdump
" ---------------------------------------------------------------------------
call assert_true(vim9debug#session#ReadMemoryAt('0x1000'))
call assert_true(s:WaitForOutput('Console', '68 65 6c 6c 6f', 10),
      \ s:Joined(vim9debug#output#Contents('Console')))
call vim9debug#ui#CloseEvalPopup()

" ---------------------------------------------------------------------------
" 9. execution requests keep the protocol in sync
" ---------------------------------------------------------------------------
call assert_true(vim9debug#session#Continue())
call assert_true(s:WaitFor('vim9debug#session#Phase() ==# "running"', 5),
      \ vim9debug#session#Phase())
let s:hover_stale = get(vim9debug#session#Hooks(), 'hover_stale', 0)
call vim9debug#session#OnHoverResult({'result': 'after continue'},
      \ s:hover_token, s:hover_seq)
call assert_equal(s:hover_stale + 1, get(vim9debug#session#Hooks(), 'hover_stale', 0))
call assert_true(vim9debug#session#StepOver())
call assert_true(vim9debug#dap#PendingCount() >= 0)
call assert_true(vim9debug#session#Stop())
call assert_false(vim9debug#session#IsActive())
call assert_equal(0, s:SignCount(s:source, 'Vim9DebugCode'))

" Offline deletion uses the same root-node rule and state cleanup when no
" adapter is active.
call assert_true(vim9debug#session#AddWatch('offline'))
call vim9debug#ui#Focus('watches')
let s:offline_lnum = 0
for s:index in range(1, len(vim9debug#variables#Contents('watches')))
  if vim9debug#variables#Contents('watches')[s:index - 1] ==# 'offline'
    let s:offline_lnum = s:index
  endif
endfor
call assert_true(s:offline_lnum > 0, 'offline watch was not rendered')
call cursor(s:offline_lnum, 1)
call assert_true(vim9debug#DeleteWatch())
call assert_equal(['x'], vim9debug#variables#WatchExpressions())
call assert_equal({}, vim9debug#variables#WatchResult('offline'))

" ---------------------------------------------------------------------------
" 10. TCP raw transport
" ---------------------------------------------------------------------------
let s:portfile = tempname()
let s:trace2 = tempname()
let s:tcp_job = job_start([s:python, s:mock, '--tcp', '0', '--port-file', s:portfile,
      \ '--split', '--source', s:source, '--trace', s:trace2])
call assert_true(s:WaitFor('filereadable(' . string(s:portfile) . ')', 15),
      \ 'mock tcp adapter did not write its port file')
let s:port = str2nr(readfile(s:portfile)[0])
call assert_true(s:port > 0)

call vim9debug#session#Start({'adapter': 'mock', 'transport': 'tcp',
      \ 'host': '127.0.0.1', 'port': s:port, 'request': 'launch', 'launch': {}})
call assert_true(s:WaitFor("vim9debug#session#Phase() ==# 'stopped'", 20),
      \ 'tcp session did not reach the stopped phase: ' . vim9debug#session#Phase())
call assert_true(s:WaitFor("get(vim9debug#session#Hooks(), 'variables', 0) >= 2", 20),
      \ 'tcp variables hook did not run')
call assert_equal(2, len(vim9debug#stack_trace#Frames()))
call assert_true(s:HasLine(vim9debug#variables#Lines(), '^Locals$'))
call assert_equal('tcp', vim9debug#session#Info().transport)
call assert_true(vim9debug#session#Stop())
call assert_false(vim9debug#session#IsActive())
if job_status(s:tcp_job) ==# 'run'
  call job_stop(s:tcp_job)
endif

" The TabClosed autocommand of the UI shell can complain when the tab is
" closed from a script (E495, no <afile>); that must not abort the test run.
try
  execute 'Vim9DebugReset'
catch
endtry
call assert_false(vim9debug#ui#IsActive())

call delete(s:source)
call delete(s:trace)
call delete(s:trace2)
call delete(s:portfile)

" ---------------------------------------------------------------------------
" result
" ---------------------------------------------------------------------------
if !empty(v:errors)
  call writefile(v:errors, '/tmp/vim9debug-test_dap.errors')
  cquit 1
endif
call writefile(['PASS'], '/tmp/vim9debug-test_dap.log')
