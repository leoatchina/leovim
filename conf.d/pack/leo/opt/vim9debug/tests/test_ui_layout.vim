" vim9debug: behaviour tests for the 5+2 UI (layout, WinBar, signs, cleanup).
"
" Run with:
"   vim --clean -Nu NONE -Es \
"     -c 'set rtp+=/mnt/users/leo/projects/vim9debug/vim9debug' \
"     -c 'runtime plugin/vim9debug.vim' \
"     -S /mnt/users/leo/projects/vim9debug/vim9debug/tests/test_ui_layout.vim \
"     -c 'qall!'
"
" Vim in -Es mode records assert failures in v:errors without setting the exit
" code, so this script explicitly cquit 1 when anything failed.

let s:root = fnamemodify(expand('<sfile>:p'), ':h:h')
if !exists('g:vim9debug_loaded')
  execute 'set runtimepath^=' . fnameescape(s:root)
  runtime plugin/vim9debug.vim
endif

if !exists('*vim9debug#Start')
  call writefile(['FAIL: plugin could not be loaded from ' . s:root],
        \ '/tmp/vim9debug-test_ui_layout.errors')
  cquit 1
endif

function! s:WinInfo(winid) abort
  let l:info = getwininfo(a:winid)
  return empty(l:info) ? {} : l:info[0]
endfunction

" Menu listing of the (global) WinBar menu; empty when no menu exists.
function! s:Menus() abort
  try
    return execute('nmenu WinBar')
  catch
    return ''
  endtry
endfunction

function! s:SignCount(group, file) abort
  let l:places = sign_getplaced(a:file, {'group': a:group})
  return empty(l:places) ? 0 : len(l:places[0].signs)
endfunction

function! s:Near(actual, expected) abort
  return abs(a:actual - a:expected) <= 1
endfunction

" ---------------------------------------------------------------------------
" 1. commands are registered with the Vim9Debug prefix
" ---------------------------------------------------------------------------
for s:cmd in ['Vim9DebugStart', 'Vim9DebugReset', 'VimDebugInfo',
      \ 'Vim9DebugBreakpoints', 'Vim9DebugShowOutput', 'Vim9DebugNextOutput',
      \ 'Vim9DebugToggleLog', 'Vim9DebugEval', 'Vim9DebugWatch',
      \ 'Vim9DebugDeleteWatch', 'Vim9DebugExpandVariable',
      \ 'Vim9DebugSetVariableValue', 'Vim9DebugReadMemory',
      \ 'Vim9DebugContinue', 'Vim9DebugPause', 'Vim9DebugStop',
      \ 'Vim9DebugRestart', 'Vim9DebugStepOver', 'Vim9DebugStepInto',
      \ 'Vim9DebugStepOut']
  call assert_equal(2, exists(':' . s:cmd), 'command missing: ' . s:cmd)
endfor
call assert_equal(0, exists(':Vim9DebugDebugInfo'))

" ---------------------------------------------------------------------------
" 2. settings defaults and g:vim9debug_* overrides
" ---------------------------------------------------------------------------
call assert_equal(50, vim9debug#settings#Int('sidebar_width'))
call assert_equal(10, vim9debug#settings#Int('bottombar_height'))
call assert_equal(15, vim9debug#settings#Int('topbar_height'))
call assert_equal(82, vim9debug#settings#Int('code_minwidth'))
call assert_equal(20, vim9debug#settings#Int('code_minheight'))
call assert_equal(10, vim9debug#settings#Int('terminal_minwidth'))
call assert_equal('auto', vim9debug#settings#String('ui_mode'))
call assert_true(vim9debug#settings#Bool('enable_winbar'))
call assert_true(vim9debug#settings#Bool('enable_auto_hover'))
call assert_equal(200, vim9debug#settings#SignPriority('vim9debugPC'))
call assert_equal(9, vim9debug#settings#SignPriority('vim9debugBP'))

let g:vim9debug_sidebar_width = 40
call assert_equal(40, vim9debug#settings#Int('sidebar_width'))
unlet g:vim9debug_sidebar_width
call assert_equal(50, vim9debug#settings#Int('sidebar_width'))

" ---------------------------------------------------------------------------
" 3. layout formula (original min_width / min_height)
" ---------------------------------------------------------------------------
call assert_equal(149, vim9debug#ui#MinWidth())
call assert_equal(50, vim9debug#ui#MinHeight())
call assert_equal('horizontal', vim9debug#ui#AutoMode(200, 60))
call assert_equal('vertical', vim9debug#ui#AutoMode(100, 60))
call assert_equal('horizontal', vim9debug#ui#AutoMode(200, 20))
" Not enough width but also not enough height -> horizontal wins.
call assert_equal('horizontal', vim9debug#ui#AutoMode(100, 20))

" ---------------------------------------------------------------------------
" 4. horizontal workspace: 5 main windows in a new tab
" ---------------------------------------------------------------------------
let s:tab_before = tabpagenr('$')
execute 'Vim9DebugStart horizontal'

call assert_true(vim9debug#ui#IsActive())
call assert_equal(s:tab_before + 1, tabpagenr('$'))
call assert_equal('horizontal', vim9debug#ui#Mode())
call assert_equal(vim9debug#ui#TabNr(), tabpagenr())

let s:w = vim9debug#ui#Windows()
call assert_equal(5, len(s:w))
for s:name in ['variables', 'watches', 'stack_trace', 'code', 'output']
  call assert_true(has_key(s:w, s:name), 'missing window: ' . s:name)
  call assert_equal(vim9debug#ui#TabNr(), win_id2tabwin(s:w[s:name])[0],
        \ 'window not in debug tab: ' . s:name)
endfor

" Real source buffer in the code window, hidden scratch buffers elsewhere.
call assert_match('Vim9Debug\.Variables\.', bufname(vim9debug#variables#Buffer('variables')))
call assert_match('Vim9Debug\.Watches\.', bufname(vim9debug#variables#Buffer('watches')))
call assert_match('Vim9Debug\.StackTrace\.', bufname(vim9debug#stack_trace#Buffer()))
call assert_match('Vim9Debug\.Output\.Console\.', bufname(vim9debug#output#Buffer('Console')))
call assert_match('Vim9Debug\.Output\.Vim9Debug\.', bufname(vim9debug#output#Buffer('Vim9Debug')))
call assert_equal('nofile', getbufvar(vim9debug#variables#Buffer('variables'), '&buftype'))
call assert_equal('prompt', getbufvar(vim9debug#variables#Buffer('watches'), '&buftype'))
call assert_equal('nofile', getbufvar(vim9debug#stack_trace#Buffer(), '&buftype'))
call assert_equal('nofile', getbufvar(vim9debug#output#Buffer('Console'), '&buftype'))

" Sizes: sidebar_width for the three left windows, equal thirds in height,
" bottombar_height for the output window.
let s:vars = s:WinInfo(s:w.variables)
let s:watch = s:WinInfo(s:w.watches)
let s:stack = s:WinInfo(s:w.stack_trace)
let s:code = s:WinInfo(s:w.code)
let s:out = s:WinInfo(s:w.output)

call assert_equal(50, s:vars.width)
call assert_equal(s:vars.width, s:watch.width)
call assert_equal(s:vars.width, s:stack.width)
call assert_equal(s:vars.height, s:watch.height)
call assert_equal(s:vars.height, s:stack.height)
call assert_true(s:vars.height > 0)
call assert_true(s:code.height > 0)
call assert_true(s:Near(s:out.height, 10), 'output height: ' . s:out.height)

" Window focus helpers.
call assert_true(vim9debug#ui#Focus('variables'))
call assert_equal(s:w.variables, win_getid())
call assert_true(vim9debug#ui#Focus('code'))

" ---------------------------------------------------------------------------
" 5. WinBar buttons per view (Vim's WinBar menu, 1:1 with the original)
" ---------------------------------------------------------------------------
call vim9debug#ui#Focus('variables')
call assert_true(vim9debug#ui#RenderWinBar())
let s:menu = s:Menus()
call assert_match('Set', s:menu)
call assert_match('Dump', s:menu)

call vim9debug#ui#Focus('watches')
call vim9debug#ui#RenderWinBar()
let s:menu = s:Menus()
for s:label in ['Add', 'Delete', '+/-', 'Set', 'Dump']
  call assert_match(s:label, s:menu, 'watches button: ' . s:label)
endfor

call vim9debug#ui#Focus('code')
call vim9debug#ui#RenderWinBar()
let s:menu = s:Menus()
for s:label in ['Stop', 'Cont', 'Pause', 'Next', 'Step', 'Out', 'Restart']
  if s:label ==# 'Restart'
    call assert_match(':call vim9debug#Restart()', s:menu)
  else
    call assert_match(s:label, s:menu, 'code button: ' . s:label)
  endif
endfor

call vim9debug#ui#Focus('output')
call vim9debug#ui#RenderWinBar()
let s:menu = s:Menus()
for s:cat in ['Console', 'stderr', 'Server', 'Vim9Debug']
  call assert_match(s:cat, s:menu, 'output button: ' . s:cat)
endfor

" StackTrace intentionally has no WinBar in the original.
call vim9debug#ui#Focus('stack_trace')
call vim9debug#ui#RenderWinBar()
call assert_equal('', substitute(s:Menus(), '--- Menus ---', '', ''))

" ---------------------------------------------------------------------------
" 6. signs (PC / BP)
" ---------------------------------------------------------------------------
call assert_true(vim9debug#signs#Defined('vim9debugPC'))
call assert_true(vim9debug#signs#Defined('vim9debugBP'))
call assert_equal('▶', trim(sign_getdefined('vim9debugPC')[0].text))
call assert_equal('●', trim(sign_getdefined('vim9debugBP')[0].text))
call assert_equal(9, len(vim9debug#signs#Names()))

let s:src = tempname() . '.vim'
call writefile(['let x = 1', 'let y = 2', 'let z = 3'], s:src)

call vim9debug#code#ShowPC({'file': s:src, 'line': 2})
call assert_equal(s:src, vim9debug#code#PCFile())
call assert_equal(2, vim9debug#code#PCLine())
call assert_equal(1, s:SignCount('Vim9DebugCode', s:src))
call assert_equal(2, vim9debug#signs#List('Vim9DebugCode', s:src)[0].lnum)
call vim9debug#code#ClearPC()
call assert_equal(0, s:SignCount('Vim9DebugCode', s:src))

" ---------------------------------------------------------------------------
" 7. Output categories, flags and switching
" ---------------------------------------------------------------------------
call assert_equal(['Console', 'stderr', 'Server', 'Vim9Debug'],
      \ vim9debug#output#Categories())
call assert_equal('Console', vim9debug#output#Active())
call assert_true(vim9debug#output#Append('stderr', ['boom']))
call assert_true(get(vim9debug#output#Flags(), 'stderr', v:false))
call assert_true(vim9debug#output#Show('stderr'))
call assert_equal('stderr', vim9debug#output#Active())
call assert_false(get(vim9debug#output#Flags(), 'stderr', v:true))
call assert_equal(['boom'], vim9debug#output#Contents('stderr'))
call assert_equal('Console', vim9debug#output#Category('stdout'))
call assert_equal('Console', vim9debug#output#Category('output'))
call assert_equal(4, len(vim9debug#output#WinBar()))

" ---------------------------------------------------------------------------
" 8. Eval popup (floating area 1)
" ---------------------------------------------------------------------------
let s:popup = vim9debug#ui#EvalPopup(['expression: 1 + 1', 'no session'])
call assert_true(s:popup > 0)
call assert_equal(s:popup, vim9debug#ui#EvalPopupId())
call assert_true(!empty(popup_getpos(s:popup)))
call vim9debug#ui#CloseEvalPopup()
call assert_equal(0, vim9debug#ui#EvalPopupId())

execute 'Vim9DebugEval 1 + 1'
call assert_true(vim9debug#ui#EvalPopupId() > 0)
call vim9debug#ui#CloseEvalPopup()
call assert_equal(0, vim9debug#ui#EvalPopupId())

" Watch list accepts entries without a DAP session.
call assert_true(vim9debug#AddWatch('foo'))
call assert_true(index(vim9debug#variables#Contents('watches'), 'foo') >= 0)

" ---------------------------------------------------------------------------
" 9. Breakpoints window (floating area 2)
" ---------------------------------------------------------------------------
execute 'Vim9DebugBreakpoints'
let s:bp = vim9debug#breakpoints#Window()
call assert_true(s:bp > 0)
call assert_equal(vim9debug#ui#BreakpointsWindow(), s:bp)
call assert_equal(1, getwinvar(s:bp, '&winfixheight'))
call assert_match('Vim9Debug\.Breakpoints\.', bufname(vim9debug#breakpoints#Buffer()))
call assert_true(s:Near(s:WinInfo(s:bp).height, 10), 'breakpoints height')

call vim9debug#ui#RenderWinBar(s:bp)
let s:menu = s:Menus()
for s:label in ['Del', 'On/Off', 'Edit', 'Clr All', 'Clr Excp', 'Save', 'Load']
  call assert_match(s:label, s:menu, 'breakpoints button: ' . s:label)
endfor

let s:item = vim9debug#breakpoints#Add(s:src, 2, 'hit here')
call assert_equal(1, len(vim9debug#breakpoints#Items()))
call assert_equal(1, s:SignCount('Vim9DebugBP', s:src))
call assert_match('hit here', vim9debug#breakpoints#Contents())
call assert_true(vim9debug#breakpoints#Remove(s:item.id))
call assert_equal(0, len(vim9debug#breakpoints#Items()))
call assert_equal(0, s:SignCount('Vim9DebugBP', s:src))

call assert_true(vim9debug#breakpoints#Toggle())
call assert_equal(0, vim9debug#breakpoints#Window())

" ---------------------------------------------------------------------------
" 10. cleanup: Reset removes tab, buffers, WinBar and signs
" ---------------------------------------------------------------------------
let s:buffer_names = [
      \ bufname(vim9debug#variables#Buffer('variables')),
      \ bufname(vim9debug#variables#Buffer('watches')),
      \ bufname(vim9debug#stack_trace#Buffer()),
      \ bufname(vim9debug#output#Buffer('Console')),
      \ bufname(vim9debug#breakpoints#Buffer()),
      \ ]

call vim9debug#signs#Place(42, 'Vim9DebugBP', 'vim9debugBP', s:src, 1)
call assert_equal(1, s:SignCount('Vim9DebugBP', s:src))

execute 'Vim9DebugReset'
call assert_false(vim9debug#ui#IsActive())
call assert_equal(s:tab_before, tabpagenr('$'))
call assert_equal({}, vim9debug#ui#Windows())
for s:bufname in s:buffer_names
  call assert_equal(0, bufexists(s:bufname), 'buffer leaked: ' . s:bufname)
endfor
call assert_equal(0, s:SignCount('Vim9DebugBP', s:src))
call assert_equal(0, s:SignCount('Vim9DebugCode', s:src))
call assert_equal('', substitute(s:Menus(), '--- Menus ---', '', ''))
call assert_false(exists('g:vim9debug_session_windows'))
if has('balloon_eval')
  call assert_equal('', &balloonexpr)
endif

" ---------------------------------------------------------------------------
" 11. vertical layout
" ---------------------------------------------------------------------------
execute 'Vim9DebugStart vertical'
call assert_equal('vertical', vim9debug#ui#Mode())
let s:w = vim9debug#ui#Windows()
let s:vars = s:WinInfo(s:w.variables)
let s:watch = s:WinInfo(s:w.watches)
let s:stack = s:WinInfo(s:w.stack_trace)
call assert_equal(s:vars.width, s:watch.width)
call assert_equal(s:vars.width, s:stack.width)
call assert_true(s:vars.width > 0)
call assert_true(s:stack.height > 0, 'topbar height: ' . s:stack.height)
call assert_true(s:Near(s:WinInfo(s:w.output).height, 10), 'vertical output height')
call assert_true(s:WinInfo(s:w.code).width > 0)
call assert_true(s:WinInfo(s:w.code).height >= 0)
call vim9debug#Reset()
call assert_equal(s:tab_before, tabpagenr('$'))

" ---------------------------------------------------------------------------
" 12. auto layout resolves through the same formula
" ---------------------------------------------------------------------------
execute 'Vim9DebugStart'
call assert_equal(vim9debug#ui#AutoMode(), vim9debug#ui#Mode())
call assert_true(index(['horizontal', 'vertical'], vim9debug#ui#Mode()) >= 0)
call vim9debug#Reset()
call assert_false(vim9debug#ui#IsActive())

call delete(s:src)

" ---------------------------------------------------------------------------
" result
" ---------------------------------------------------------------------------
if !empty(v:errors)
  call writefile(v:errors, '/tmp/vim9debug-test_ui_layout.errors')
  cquit 1
endif
call writefile(['PASS'], '/tmp/vim9debug-test_ui_layout.log')
