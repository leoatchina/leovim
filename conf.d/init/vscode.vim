source $LEOVIM_PLUG_DIR/common.vim
" ------------------------
" basic enhanced shortcut
" ------------------------
nnoremap \| <Cmd>lua require('vscode-neovim').action("git.openChange")<CR>
nnoremap <Cr> <Cmd>lua require('vscode-neovim').action("workbench.action.navigateForward")<CR>
xnoremap <C-c> <Cmd>lua require('vscode-neovim').action('editor.action.clipboardCopyAction')<CR><ESC>
nnoremap <C-s> <Cmd>lua require('vscode-neovim').action('workbench.action.files.save')<CR>
nnoremap <C-h> <Cmd>lua require('vscode-neovim').action("editor.action.startFindReplaceAction")<CR>
nnoremap <C-n> <Cmd>lua require('vscode-neovim').action("editor.action.addSelectionToNextFindMatch")<CR>
nnoremap s<Cr> <Cmd>lua require('vscode-neovim').action('workbench.action.findInFiles', {args = {query = vim.fn['utils#path']('<cword>')}})<CR>
nnoremap <C-a> <Cmd>lua require('vscode-neovim').action("editor.action.selectAll")<CR>
xnoremap <C-x> <Cmd>lua require('vscode-neovim').action('editor.action.clipboardCutAction')<CR><ESC>
nnoremap <C-x> x
" quickfix
nnoremap <C-.> <Cmd>lua require('vscode-neovim').action("keyboard-quickfix.openQuickFix")<CR>
" open mru view
nnoremap <leader>u <Cmd>lua require('vscode-neovim').action("workbench.action.openRecent")<CR>
" open view
nnoremap <leader>s <Cmd>lua require('vscode-neovim').action("workbench.action.openView")<CR>
" open file
nnoremap <leader>b <Cmd>lua require('vscode-neovim').action("workbench.action.quickOpen")<CR>
" marker
nnoremap <leader>; <Cmd>lua require('vscode-neovim').action("editor.action.marker.nextInFiles")<CR>
nnoremap <leader>, <Cmd>lua require('vscode-neovim').action("editor.action.marker.prevInFiles")<CR>
" codeaction
nnoremap <leader>a <Cmd>lua require('vscode-neovim').action("editor.action.sourceAction")<CR>
" symbol
nnoremap <leader>t <Cmd>lua require('vscode-neovim').action("workbench.action.gotoSymbol")<CR>
nnoremap <leader>e <Cmd>lua require('vscode-neovim').action("editor.action.accessibleViewGoToSymbol")<CR>
" incoming/outgoing calls
nnoremap <leader>l <Cmd>lua require('vscode-neovim').action("references-view.showOutgoingCalls")<CR>
nnoremap <leader>h <Cmd>lua require('vscode-neovim').action("references-view.showIncomingCalls")<CR>
" ------------------------
" format
" ------------------------
xnoremap M <Cmd>lua require('vscode-neovim').action('editor.action.formatSelection')<CR>
nnoremap M <Cmd>lua require('vscode-neovim').action('editor.action.formatDocument.multiple')<CR>
" ------------------------
" vscode specially mapping
" ------------------------
xnoremap <C-S-P> <Cmd>lua require('vscode-neovim').action("workbench.action.showCommands")<CR>
nnoremap <C-o> <Cmd>lua require('vscode-neovim').action("workbench.action.navigateBack")<CR>
nnoremap <C-f> <Cmd>lua require('vscode-neovim').action("actions.find")<CR>
" -------------------------------------
" for debug or repl send or run
" -------------------------------------
nnoremap J <Cmd>lua require('vscode-neovim').action("editor.debug.action.showDebugHover")<Cr>
nnoremap <S-Cr> viB<C-Cr>
nnoremap <leader>] <Cmd>lua require('vscode-neovim').action("editor.debug.action.goToNextBreakpoint")<Cr>
nnoremap <leader>[ <Cmd>lua require('vscode-neovim').action("editor.debug.action.goToPreviousBreakpoint")<Cr>
" ------------------------
" window
" ------------------------
function! s:split(...) abort
    let direction = a:1
    let file = exists('a:2') ? a:2 : ''
    call luaeval("require('vscode-neovim').call(_A)", direction ==# 'h' ? 'workbench.action.splitEditorDown' : 'workbench.action.splitEditorRight')
    if !empty(file)
        call VSCodeExtensionNotify('open-file', utils#path(file), 'all')
    endif
endfunction
function! s:splitNew(...)
    let file = a:2
    call s:split(a:1, empty(file) ? '__vscode_new__' : file)
endfunction
function! s:closeOtherEditors()
    lua require('vscode-neovim').action('workbench.action.closeEditorsInOtherGroups')
    lua require('vscode-neovim').action('workbench.action.closeOtherEditors')
endfunction
function! s:manageEditorHeight(...)
    let count = a:1
    let to = a:2
    for i in range(1, count ? count : 1)
        call luaeval("require('vscode-neovim').action(_A)", to ==# 'increase' ? 'workbench.action.increaseViewHeight' : 'workbench.action.decreaseViewHeight')
    endfor
endfunction
function! s:manageEditorWidth(...)
    let count = a:1
    let to = a:2
    for i in range(1, count ? count : 1)
        call luaeval("require('vscode-neovim').action(_A)", to ==# 'increase' ? 'workbench.action.increaseViewWidth' : 'workbench.action.decreaseViewWidth')
    endfor
endfunction
command! -complete=file -nargs=? Split call <SID>split('h', <q-args>)
command! -complete=file -nargs=? Vsplit call <SID>split('v', <q-args>)
command! -complete=file -nargs=? New call <SID>split('h', '__vscode_new__')
command! -complete=file -nargs=? Vnew call <SID>split('v', '__vscode_new__')
command! -bang Only if <q-bang> ==# '!' | call <SID>closeOtherEditors() | else | lua require('vscode-neovim').action('workbench.action.joinAllGroups') | endif
" buffer management
nnoremap <C-w>n <Cmd>call <SID>splitNew('h', '__vscode_new__')<CR>
xnoremap <C-w>n <Cmd>call <SID>splitNew('h', '__vscode_new__')<CR>
nnoremap <C-w>q <Cmd>lua require('vscode-neovim').action('workbench.action.closeActiveEditor')<CR>
xnoremap <C-w>q <Cmd>lua require('vscode-neovim').action('workbench.action.closeActiveEditor')<CR>
nnoremap <C-w>c <Cmd>lua require('vscode-neovim').action('workbench.action.closeActiveEditor')<CR>
xnoremap <C-w>c <Cmd>lua require('vscode-neovim').action('workbench.action.closeActiveEditor')<CR>
nnoremap <C-w><C-c> <Cmd>lua require('vscode-neovim').action('workbench.action.closeActiveEditor')<CR>
xnoremap <C-w><C-c> <Cmd>lua require('vscode-neovim').action('workbench.action.closeActiveEditor')<CR>
" window/splits management
nnoremap <C-w>s <Cmd>call <SID>split('h')<CR>
xnoremap <C-w>s <Cmd>call <SID>split('h')<CR>
nnoremap <C-w><C-s> <Cmd>call <SID>split('h')<CR>
xnoremap <C-w><C-s> <Cmd>call <SID>split('h')<CR>
nnoremap <C-w>v <Cmd>call <SID>split('v')<CR>
xnoremap <C-w>v <Cmd>call <SID>split('v')<CR>
nnoremap <C-w><C-v> <Cmd>call <SID>split('v')<CR>
xnoremap <C-w><C-v> <Cmd>call <SID>split('v')<CR>
nnoremap <C-w>= <Cmd>lua require('vscode-neovim').action('workbench.action.evenEditorWidths')<CR>
xnoremap <C-w>= <Cmd>lua require('vscode-neovim').action('workbench.action.evenEditorWidths')<CR>
nnoremap <C-w>_ <Cmd>lua require('vscode-neovim').action('workbench.action.toggleEditorWidths')<CR>
xnoremap <C-w>_ <Cmd>lua require('vscode-neovim').action('workbench.action.toggleEditorWidths')<CR>
nnoremap <C-w>+ <Cmd>call <SID>manageEditorHeight(v:count, 'increase')<CR>
xnoremap <C-w>+ <Cmd>call <SID>manageEditorHeight(v:count, 'increase')<CR>
nnoremap <C-w>- <Cmd>call <SID>manageEditorHeight(v:count, 'decrease')<CR>
xnoremap <C-w>- <Cmd>call <SID>manageEditorHeight(v:count, 'decrease')<CR>
nnoremap <C-w>> <Cmd>call <SID>manageEditorWidth(v:count,  'increase')<CR>
xnoremap <C-w>> <Cmd>call <SID>manageEditorWidth(v:count,  'increase')<CR>
nnoremap <C-w>< <Cmd>call <SID>manageEditorWidth(v:count,  'decrease')<CR>
xnoremap <C-w>< <Cmd>call <SID>manageEditorWidth(v:count,  'decrease')<CR>
nnoremap <C-w>o <Cmd>lua require('vscode-neovim').action('workbench.action.joinAllGroups')<CR>
xnoremap <C-w>o <Cmd>lua require('vscode-neovim').action('workbench.action.joinAllGroups')<CR>
nnoremap <C-w><C-o> <Cmd>lua require('vscode-neovim').action('workbench.action.joinAllGroups')<CR>
xnoremap <C-w><C-o> <Cmd>lua require('vscode-neovim').action('workbench.action.joinAllGroups')<CR>
" window navigation
nnoremap <C-w>j <Cmd>lua require('vscode-neovim').action('workbench.action.focusBelowGroup')<CR>
xnoremap <C-w>j <Cmd>lua require('vscode-neovim').action('workbench.action.focusBelowGroup')<CR>
nnoremap <C-w>k <Cmd>lua require('vscode-neovim').action('workbench.action.focusAboveGroup')<CR>
xnoremap <C-w>k <Cmd>lua require('vscode-neovim').action('workbench.action.focusAboveGroup')<CR>
nnoremap <C-w>h <Cmd>lua require('vscode-neovim').action('workbench.action.focusLeftGroup')<CR>
xnoremap <C-w>h <Cmd>lua require('vscode-neovim').action('workbench.action.focusLeftGroup')<CR>
nnoremap <C-w>l <Cmd>lua require('vscode-neovim').action('workbench.action.focusRightGroup')<CR>
xnoremap <C-w>l <Cmd>lua require('vscode-neovim').action('workbench.action.focusRightGroup')<CR>
nnoremap <C-w><Down> <Cmd>lua require('vscode-neovim').action('workbench.action.focusBelowGroup')<CR>
xnoremap <C-w><Down> <Cmd>lua require('vscode-neovim').action('workbench.action.focusBelowGroup')<CR>
nnoremap <C-w><Up> <Cmd>lua require('vscode-neovim').action('workbench.action.focusAboveGroup')<CR>
xnoremap <C-w><Up> <Cmd>lua require('vscode-neovim').action('workbench.action.focusAboveGroup')<CR>
nnoremap <C-w><Left> <Cmd>lua require('vscode-neovim').action('workbench.action.focusLeftGroup')<CR>
xnoremap <C-w><Left> <Cmd>lua require('vscode-neovim').action('workbench.action.focusLeftGroup')<CR>
nnoremap <C-w><Right> <Cmd>lua require('vscode-neovim').action('workbench.action.focusRightGroup')<CR>
xnoremap <C-w><Right> <Cmd>lua require('vscode-neovim').action('workbench.action.focusRightGroup')<CR>
nnoremap <C-w><C-j> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToBelowGroup')<CR>
xnoremap <C-w><C-j> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToBelowGroup')<CR>
nnoremap <C-w><C-i> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToAboveGroup')<CR>
xnoremap <C-w><C-i> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToAboveGroup')<CR>
nnoremap <C-w><C-h> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToLeftGroup')<CR>
xnoremap <C-w><C-h> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToLeftGroup')<CR>
nnoremap <C-w><C-l> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToRightGroup')<CR>
xnoremap <C-w><C-l> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToRightGroup')<CR>
nnoremap <C-w><C-Down> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToBelowGroup')<CR>
xnoremap <C-w><C-Down> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToBelowGroup')<CR>
nnoremap <C-w><C-Up> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToAboveGroup')<CR>
xnoremap <C-w><C-Up> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToAboveGroup')<CR>
nnoremap <C-w><C-Left> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToLeftGroup')<CR>
xnoremap <C-w><C-Left> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToLeftGroup')<CR>
nnoremap <C-w><C-Right> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToRightGroup')<CR>
xnoremap <C-w><C-Right> <Cmd>lua require('vscode-neovim').action('workbench.action.moveEditorToRightGroup')<CR>
nnoremap <C-w><S-Down> <Cmd>lua require('vscode-neovim').action('workbench.action.moveActiveEditorGroupDown')<CR>
xnoremap <C-w><S-Down> <Cmd>lua require('vscode-neovim').action('workbench.action.moveActiveEditorGroupDown')<CR>
nnoremap <C-w><S-Up> <Cmd>lua require('vscode-neovim').action('workbench.action.moveActiveEditorGroupUp')<CR>
xnoremap <C-w><S-Up> <Cmd>lua require('vscode-neovim').action('workbench.action.moveActiveEditorGroupUp')<CR>
nnoremap <C-w><S-Left> <Cmd>lua require('vscode-neovim').action('workbench.action.moveActiveEditorGroupLeft')<CR>
xnoremap <C-w><S-Left> <Cmd>lua require('vscode-neovim').action('workbench.action.moveActiveEditorGroupLeft')<CR>
nnoremap <C-w><S-Right> <Cmd>lua require('vscode-neovim').action('workbench.action.moveActiveEditorGroupRight')<CR>
xnoremap <C-w><S-Right> <Cmd>lua require('vscode-neovim').action('workbench.action.moveActiveEditorGroupRight')<CR>
nnoremap <C-w>w <Cmd>lua require('vscode-neovim').action('workbench.action.focusNextGroup')<CR>
xnoremap <C-w>w <Cmd>lua require('vscode-neovim').action('workbench.action.focusNextGroup')<CR>
nnoremap <C-w><C-w> <Cmd>lua require('vscode-neovim').action('workbench.action.focusNextGroup')<CR>
xnoremap <C-w><C-w> <Cmd>lua require('vscode-neovim').action('workbench.action.focusNextGroup')<CR>
nnoremap <C-w>W <Cmd>lua require('vscode-neovim').action('workbench.action.focusPreviousGroup')<CR>
xnoremap <C-w>W <Cmd>lua require('vscode-neovim').action('workbench.action.focusPreviousGroup')<CR>
nnoremap <C-w>f <Cmd>lua require('vscode-neovim').action('workbench.action.focusFirstEditorGroup')<CR>
xnoremap <C-w>f <Cmd>lua require('vscode-neovim').action('workbench.action.focusFirstEditorGroup')<CR>
nnoremap <C-w>b <Cmd>lua require('vscode-neovim').action('workbench.action.focusLastEditorGroup')<CR>
xnoremap <C-w>b <Cmd>lua require('vscode-neovim').action('workbench.action.focusLastEditorGroup')<CR>
