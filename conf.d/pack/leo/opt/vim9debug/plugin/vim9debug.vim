vim9script
# vim9debug: a Vim 9.1 debugging front-end (vimspector UI rewritten in Vim9
# script, no |+python| dependency).
#
# This file only registers the user commands and the global autocommands;
# all behaviour lives in autoload/vim9debug/*.vim.  Every command uses the
# Vim9Debug prefix except the approved VimDebugInfo diagnostic command.

if has('nvim')
  echohl ErrorMsg
  echomsg 'vim9debug: Neovim is not supported; vim9script requires Vim 9.1+'
  echohl None
  finish
endif

if v:version < 901
  echohl ErrorMsg
  echomsg 'vim9debug: Vim 9.1 or newer is required (found ' .. v:version .. ')'
  echohl None
  finish
endif

if exists('g:vim9debug_loaded')
  finish
endif
g:vim9debug_loaded = 1
g:vim9debug_version = '0.1.0-ui'

# Load the public facade now.  Besides making command failures explicit at
# startup, this lets exists('*vim9debug#Start') reflect the registered API.
silent! call vim9debug#Version()

# ---------------------------------------------------------------- workspace

command! -bar -nargs=?
      \ Vim9DebugStart
      \ call vim9debug#Start(<q-args>)

command! -bar -nargs=0
      \ Vim9DebugReset
      \ call vim9debug#Reset()

command! -bar -nargs=0
      \ VimDebugInfo
      \ call vim9debug#DebugInfo()

# ---------------------------------------------------------------- windows

command! -bar -nargs=0
      \ Vim9DebugBreakpoints
      \ call vim9debug#Breakpoints()

command! -bar -nargs=? -complete=customlist,vim9debug#output#CompleteOutput
      \ Vim9DebugShowOutput
      \ call vim9debug#ShowOutput(<q-args>)

command! -bar -nargs=0
      \ Vim9DebugNextOutput
      \ call vim9debug#NextOutput()

command! -bar -nargs=0
      \ Vim9DebugToggleLog
      \ call vim9debug#ToggleLog()

command! -bar -nargs=? -complete=custom,vim9debug#CompleteExpr
      \ Vim9DebugEval
      \ call vim9debug#Eval(<q-args>)

command! -bar -nargs=? -complete=custom,vim9debug#CompleteExpr
      \ Vim9DebugWatch
      \ call vim9debug#AddWatch(<q-args>)

command! -bar -nargs=0
      \ Vim9DebugDeleteWatch
      \ call vim9debug#DeleteWatch()

command! -bar -nargs=0
      \ Vim9DebugExpandVariable
      \ call vim9debug#ExpandVariable()

command! -bar -nargs=0
      \ Vim9DebugSetVariableValue
      \ call vim9debug#SetVariableValue()

command! -bar -nargs=0
      \ Vim9DebugReadMemory
      \ call vim9debug#ReadMemory()

# ---------------------------------------------------------------- execution

command! -bar -nargs=0
      \ Vim9DebugContinue
      \ call vim9debug#Continue()

command! -bar -nargs=0
      \ Vim9DebugPause
      \ call vim9debug#Pause()

command! -bar -nargs=0
      \ Vim9DebugStop
      \ call vim9debug#Stop()

command! -bar -nargs=0
      \ Vim9DebugRestart
      \ call vim9debug#Restart()

command! -bar -nargs=0
      \ Vim9DebugStepOver
      \ call vim9debug#StepOver()

command! -bar -nargs=0
      \ Vim9DebugStepInto
      \ call vim9debug#StepInto()

command! -bar -nargs=0
      \ Vim9DebugStepOut
      \ call vim9debug#StepOut()

# ---------------------------------------------------------------- session files

command! -bar -nargs=? -complete=file
      \ Vim9DebugWriteSessionFile
      \ call vim9debug#WriteSessionFile(<q-args>)

command! -bar -nargs=? -complete=file
      \ Vim9DebugReadSessionFile
      \ call vim9debug#ReadSessionFile(<q-args>)

# ---------------------------------------------------------------- installer
#
# These are registered here rather than inside the autoload module so the user
# can type :Vim9DebugInstall immediately after plugin startup.  Calling the
# autoload functions is enough to load their implementation.

command! -bar -nargs=* -complete=customlist,vim9debug#installer#Complete
      \ Vim9DebugInstall
      \ call vim9debug#installer#CommandInstall(<q-args>)

command! -bar -nargs=* -complete=customlist,vim9debug#installer#Complete
      \ Vim9DebugUpdate
      \ call vim9debug#installer#CommandUpdate(<q-args>)

# ---------------------------------------------------------------- autocommands

augroup Vim9Debug
  autocmd!
  autocmd TabClosed * call vim9debug#ui#OnTabClosed(expand('<afile>'))
augroup END

# Dummy User events, so that user configuration can hook into the lifecycle the
# same way the original plugin does.
augroup Vim9DebugUserAutoCmds
  autocmd!
  autocmd User Vim9DebugUICreated       :
  autocmd User Vim9DebugUIDestroyed     :
  autocmd User Vim9DebugJumpedToFrame   :
  autocmd User Vim9DebugDebugEnded      :
augroup END
