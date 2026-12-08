" vim9debug: static and runtime specification contract tests.
"
" This suite intentionally does not exercise debugger behaviour.  It checks the
" product constraints that must remain true even when the implementation is
" refactored: pure Vim9 script sources, vim9debug# / Vim9Debug naming, the
" Vim-only boundary and the five approved built-in gadgets.

let s:root = fnamemodify(expand('<sfile>:p'), ':h:h')
if !exists('g:vim9debug_loaded')
  execute 'set runtimepath^=' . fnameescape(s:root)
  runtime plugin/vim9debug.vim
endif

function! s:SourceFiles() abort
  let l:seen = {}
  let l:files = []
  for l:pattern in ['plugin/*.vim', 'plugin/**/*.vim', 'autoload/*.vim', 'autoload/**/*.vim']
    for l:file in globpath(s:root, l:pattern, 0, 1)
      if !has_key(l:seen, l:file)
        let l:seen[l:file] = 1
        call add(l:files, l:file)
      endif
    endfor
  endfor
  return sort(l:files)
endfunction

" 1. Every implementation source is a Vim9 script and contains no Python bridge.
let s:files = s:SourceFiles()
call assert_true(len(s:files) >= 16, 'implementation source files missing')
for s:file in s:files
  let s:lines = readfile(s:file)
  call assert_true(!empty(s:lines), 'empty source: ' . s:file)
  call assert_equal('vim9script', s:lines[0], 'first line is not vim9script: ' . s:file)
  let s:lnum = 0
  for s:line in s:lines
    let s:lnum += 1
    call assert_false(s:line =~# '\vhas\([''"]python',
          \ s:file . ':' . s:lnum . ' uses has(''python'')')
    call assert_false(s:line =~# '\vpy3?file|python3? <<|pyxeval|py3eval',
          \ s:file . ':' . s:lnum . ' uses a Python bridge')
  endfor
endfor

" 2. The plugin boundary is Vim 9.1 only and rejects Neovim explicitly.
let s:plugin = join(readfile(s:root . '/plugin/vim9debug.vim'), "\n")
call assert_match('has(''nvim'')', s:plugin)
call assert_match('v:version < 901', s:plugin)
call assert_false(has('nvim'), 'contract tests must run in Vim, not Neovim')
call assert_true(v:version >= 901, 'Vim 9.1 is required')

" 3. Runtime command surface: 24 statically registered commands.
call vim9debug#installer#Complete('')
let s:commands = [
      \ 'Vim9DebugStart', 'Vim9DebugReset', 'VimDebugInfo',
      \ 'Vim9DebugBreakpoints', 'Vim9DebugShowOutput', 'Vim9DebugNextOutput',
      \ 'Vim9DebugToggleLog', 'Vim9DebugEval', 'Vim9DebugWatch',
      \ 'Vim9DebugDeleteWatch', 'Vim9DebugExpandVariable',
      \ 'Vim9DebugSetVariableValue', 'Vim9DebugReadMemory',
      \ 'Vim9DebugContinue', 'Vim9DebugPause', 'Vim9DebugStop',
      \ 'Vim9DebugRestart', 'Vim9DebugStepOver', 'Vim9DebugStepInto',
      \ 'Vim9DebugStepOut', 'Vim9DebugWriteSessionFile',
      \ 'Vim9DebugReadSessionFile', 'Vim9DebugInstall', 'Vim9DebugUpdate']
call assert_equal(24, len(s:commands))
for s:cmd in s:commands
  if s:cmd ==# 'VimDebugInfo'
    call assert_match('^VimDebugInfo$', s:cmd)
  else
    call assert_match('^Vim9Debug', s:cmd)
  endif
  call assert_equal(2, exists(':' . s:cmd), 'missing command: ' . s:cmd)
endfor
call assert_equal(0, exists(':Vim9DebugDebugInfo'), 'old debug info command must be removed')

" 4. The public facade and module entry points use the vim9debug# prefix.
for s:func in ['vim9debug#Start', 'vim9debug#Reset', 'vim9debug#DebugInfo',
      \ 'vim9debug#Eval', 'vim9debug#AddWatch', 'vim9debug#DeleteWatch']
  call assert_true(exists('*' . s:func), 'missing public function: ' . s:func)
  call assert_match('^vim9debug#', s:func)
endfor
for s:func in ['vim9debug#dap#Reset', 'vim9debug#session#Info',
      \ 'vim9debug#ui#IsActive', 'vim9debug#config#Load',
      \ 'vim9debug#templates#Expand', 'vim9debug#gadgets#Names',
      \ 'vim9debug#installer#Plan', 'vim9debug#settings#Defaults']
  try
    call call(s:func, [])
  catch
    " Some functions need arguments or state; loading them is what matters here.
  endtry
  call assert_true(exists('*' . s:func), 'module function did not autoload: ' . s:func)
endfor

" Static definitions that are public autoload functions must not use another
" namespace.  Internal def helpers are intentionally script-local and allowed.
for s:file in s:files
  let s:lnum = 0
  for s:line in readfile(s:file)
    let s:lnum += 1
    if s:line =~# '^\s*legacy\s\+def\s\+'
      call assert_match('^\s*legacy\s\+def\s\+vim9debug#', s:line,
            \ s:file . ':' . s:lnum . ' public definition without vim9debug#')
    endif
  endfor
endfor

" 5. The approved built-in gadget set is exactly these thirteen entries, in order.
call assert_equal(['debugpy', 'vscode-cpptools', 'CodeLLDB', 'delve',
      \ 'vscode-js-debug', 'vscode-java-debug', 'tclpro', 'netcoredbg',
      \ 'vscode-bash-debug', 'vscode-php-debug', 'vscode-firefox-debug',
      \ 'debugger-for-chrome', 'local-lua-debugger-vscode'],
      \ vim9debug#gadgets#BuiltinNames())

let s:test_gadget_root = tempname() . '/gadgets'
let g:vim9debug_gadget_root = s:test_gadget_root
let s:bash_document = vim9debug#templates#Build('bash')
let s:bash_entry = s:bash_document.configurations[s:bash_document.default]
call assert_equal(vim9debug#gadgets#Dir('vscode-bash-debug')
      \ . '/extension/bashdb_dir/bashdb',
      \ s:bash_entry.configuration.pathBashdb)
unlet g:vim9debug_gadget_root

" 6. Documentation keeps the support boundary and extension mechanism visible.
for s:doc in ['README.md', 'doc/vim9debug.txt']
  let s:text = join(readfile(s:root . '/' . s:doc), "\n")
  for s:token in ['Vim 9.1', 'Neovim', 'debugpy', 'vscode-cpptools',
        \ 'CodeLLDB', 'delve', 'vscode-js-debug', 'vscode-java-debug',
        \ 'tclpro', 'netcoredbg', 'vscode-bash-debug', 'vscode-php-debug',
        \ 'vscode-firefox-debug', 'debugger-for-chrome',
        \ 'local-lua-debugger-vscode', 'g:vim9debug_custom_gadgets']
    call assert_true(stridx(s:text, s:token) >= 0,
          \ s:doc . ' missing token: ' . s:token)
  endfor
  call assert_match('\cnon-goal', s:text, s:doc . ' does not state non-goals')
endfor

if !empty(v:errors)
  call writefile(v:errors, '/tmp/vim9debug-test_spec_contract.errors')
  cquit 1
endif
call writefile(['PASS'], '/tmp/vim9debug-test_spec_contract.log')
