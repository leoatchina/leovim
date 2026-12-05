" --------------------------
" basic terminal map
" --------------------------
tmap <expr><C-r> '<C-\><C-n>"'.nr2char(getchar()).'pi'
" --------------------------
" open terminal
" --------------------------
if has('nvim')
    command! TermPackD tabe | call termopen([&shell], {'cwd': utils#path('~/.leovim.d')})
    nnoremap <silent><M-h>D :TermPackD<Cr>i
else
    nnoremap <silent><M-h>D :tab terminal<CR>cd ~/.leovim.d<tab><CR>
endif
tnoremap <silent><C-v> <C-\><C-n>
tnoremap <silent><M-q> <C-\><C-n>:ConfirmQuit<Cr>
tnoremap <silent><M-w> <C-\><C-n>:tabclose<Cr>
tnoremap <silent><M-W> <C-\><C-n>:tabonly<Cr>i
" ---------------------------------------------------------
" floaterm
" ---------------------------------------------------------
" lazy-load bootstrap keys live in plugin/terminal.vim
let g:floaterm_open_command = 'drop'
let g:floaterm_wintype  = 'split'
let g:floaterm_position = 'belowright'
let g:floaterm_height = 0.3
if utils#is_win()
    let g:floaterm_shell = get(g:, 'floaterm_shell', 'cmd.exe')
elseif executable('zsh') && has('nvim')
    let g:floaterm_shell = get(g:, 'floaterm_shell', 'zsh')
else
    let g:floaterm_shell = get(g:, 'floaterm_shell', 'bash')
endif
" ---------------------------------------------------------
" enhanced functions and commands
" ---------------------------------------------------------
let g:floaterm#parameters = {}
let g:floaterm#parameters.right = " --wintype=vsplit --width=0.382"
let g:floaterm#parameters.belowright = " --wintype=split --height=0.3"
if g:has_popup_floating
    let g:floaterm#parameters.center = " --wintype=float --width=0.618 --height=0.618"
    let g:floaterm#parameters.topright = " --wintype=float --width=0.45 --height=0.618"
    let g:floaterm#parameters.bottomright = " --wintype=float --width=0.45 --height=0.3"
endif
function! floaterm#select_pos()
    let positions = ['Right', 'Belowright', 'Tab', 'Center', 'Topright', 'BottomRight']
    if g:has_popup_floating == 0
        let positions = positions[:2]
    endif
    let title = 'Choose a Terminal Position'
    let pos = tolower(utils#choose_one(positions, title, 0))
    if empty(pos)
        return
    endif
    if pos == 'tab'
        if has('nvim')
            tabnew | terminal
            call feedkeys('i')
        else
            tab terminal
        endif
    else
        let position = " --position=" . pos
        let cmd = "FloatermNew" . g:floaterm#parameters[pos] . position
        execute cmd
    endif
endfunction
command! FloatermOpenPos call floaterm#select_pos()
" ---------------------------------------------------------
" floaterm: settings in cfg/floaterm.vim, bootstrap keys here
" ---------------------------------------------------------
command! FloatermCommands call FzfCallCommands('FloatermCommands', 'Floaterm')
nnoremap <silent><leader>f: :FloatermCommands<Cr>
" ------------------------------
" repl send
" ------------------------------
nnoremap <M-r><M-i> <C-w><C-w>
xnoremap <M-r><M-i> <ESC><C-w><C-w>
tnoremap <M-r><M-i> <C-\><C-n><C-w><C-w>
" NOTE: ! means keep in current line
nnoremap <silent><M-r>o    :FloatermReplStart<Cr>
nnoremap <silent><M-r><Cr> :FloatermReplSendCrOrStart!<Cr>
" repl line send
nnoremap <silent><M-r>n :FloatermReplSend<Cr>
nnoremap <silent><M-r>l :FloatermReplSend!<Cr>
xnoremap <silent><M-r>n :FloatermReplSend<Cr>
xnoremap <silent><M-r>l :FloatermReplSend!<Cr>
nnoremap <silent><M-r>q :FloatermReplSendExit<Cr>
nnoremap <silent><M-r>L :FloatermReplSendClear<Cr>
" repl block send
xnoremap <silent><M-r><M-r>   :FloatermReplSend<Cr>
xnoremap <silent><M-r><Space> :FloatermReplSend!<Cr>
nnoremap <silent><M-r><M-r>   :FloatermReplSendBlock<Cr>
nnoremap <silent><M-r><Space> :FloatermReplSendBlock!<Cr>
" repl send above/below/all lines
nnoremap <silent><M-r>b :FloatermReplSendFromBegin!<Cr>
nnoremap <silent><M-r>e :FloatermReplSendToEnd!<Cr>
nnoremap <silent><M-r>a :FloatermReplSendAll!<Cr>
" repl send word
nnoremap <silent><M-r>k :FloatermReplSendWord<Cr>
xnoremap <silent><M-r>k :FloatermReplSendWord<Cr>
" repl mark print send
nnoremap <silent><M-r>m :FloatermReplMark<Cr>
xnoremap <silent><M-r>m :FloatermReplMark<Cr>
nnoremap <silent><M-r>s :FloatermReplSendMark<Cr>
nnoremap <silent><M-r>S :FloatermReplShowMark<Cr>
" ------------------------------
" ai agent
" ------------------------------
nnoremap <M-i><M-i> <C-w><C-w>
xnoremap <M-i><M-i> <ESC><C-w><C-w>
tnoremap <M-i><M-i> <C-\><C-n><C-w><C-w>
" start or cr
nnoremap <silent><M-i>o       :FloatermAiStart<Cr>
nnoremap <silent><M-i><Cr>    :FloatermAiStart!<Cr>
nnoremap <silent><M-i><Space> :FloatermAiSendCr<Cr>
" send, NOTE ! means start in curr editing buffer
nnoremap <silent><M-i>l :FloatermAiSendLine<Cr>
xnoremap <silent><M-i>l :FloatermAiSendLine<Cr>
nnoremap <silent><M-i>f :FloatermAiSendFile<Cr>
nnoremap <silent><M-i>d :FloatermAiSendDir<Cr>
nnoremap <silent><M-i>p :FloatermAiFzfFiles<Cr>
nnoremap <silent><M-i><M-l> :FloatermAiSendLine!<Cr>
xnoremap <silent><M-i><M-l> :FloatermAiSendLine!<Cr>
nnoremap <silent><M-i><M-f> :FloatermAiSendFile!<Cr>
nnoremap <silent><M-i><M-d> :FloatermAiSendDir!<Cr>
nnoremap <silent><M-i><M-p> :FloatermAiFzfFiles!<Cr>
if executable('yazi')
    command! FloaatermYazi exec "FloatermNew --opener=drop yazi"
    nnoremap <silent><nowait><leader>fy :FloatermYazi<Cr>
endif
" ------------------------------
" find key for floaterm
" ------------------------------
function! s:bind_keymap(mapvar, command) abort
    if !utils#has_map(a:mapvar, 'n')
        execute printf('nnoremap <silent>%s :%s<CR>', a:mapvar, a:command)
    endif
    execute printf('inoremap <silent>%s <C-o>:%s<CR>', a:mapvar, a:command)
    execute printf('tnoremap <silent>%s <C-\><C-n>:%s<CR>', a:mapvar, a:command)
endfunction
function! s:floaterm_new_list()
    if floaterm#buflist#curr() <= 0
        execute 'FloatermNew --cwd=' . fnameescape(utils#get_dir(expand('%')))
    else
        FloatermFzfList
    endif
endfunction
command! FloatermNewOrList call s:floaterm_new_list()
call s:bind_keymap('<M-->', 'FloatermToggle')
call s:bind_keymap('<M-_>', 'FloatermHide')
call s:bind_keymap('<M-{>', 'FloatermPrev')
call s:bind_keymap('<M-}>', 'FloatermNext')
call s:bind_keymap('<M-+>', 'FloatermOpenPos')
call s:bind_keymap('<M-=>', 'FloatermNewOrList')
