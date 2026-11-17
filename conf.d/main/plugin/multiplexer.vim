" Skip in VSCode environment
if utils#is_vscode()
    finish
endif
augroup leovim_multiplexer
    autocmd!
augroup END

if pack#installed('vim-tmux-navigator')
    let g:tmux_navigator_no_mappings = 1
    nnoremap <silent><M-H> :TmuxNavigateLeft<cr>
    nnoremap <silent><M-J> :TmuxNavigateDown<cr>
    nnoremap <silent><M-K> :TmuxNavigateUp<cr>
    nnoremap <silent><M-L> :TmuxNavigateRight<cr>
    inoremap <silent><M-H> <C-o>:TmuxNavigateLeft<cr>
    inoremap <silent><M-J> <C-o>:TmuxNavigateDown<cr>
    inoremap <silent><M-K> <C-o>:TmuxNavigateUp<cr>
    inoremap <silent><M-L> <C-o>:TmuxNavigateRight<cr>
    if g:has_terminal
        tnoremap <silent><M-H> <C-\><C-n>:TmuxNavigateLeft<cr>
        tnoremap <silent><M-J> <C-\><C-n>:TmuxNavigateDown<cr>
        tnoremap <silent><M-K> <C-\><C-n>:TmuxNavigateUp<cr>
        tnoremap <silent><M-L> <C-\><C-n>:TmuxNavigateRight<cr>
        tnoremap <silent><C-w><C-w> <C-\><C-n>:TmuxNavigatePrevious<cr>
    endif
elseif pack#installed('vim-herdr-navigation')
    function! s:HerdrFocus(dir) abort
        let l:herdr = empty($HERDR_BIN_PATH) ? 'herdr' : $HERDR_BIN_PATH
        call system(shellescape(l:herdr) . ' pane focus --direction ' . a:dir . ' --current')
    endfunction
    function! s:Navigate(wincmd, dir) abort
        let l:prev = winnr()
        execute 'noautocmd silent! wincmd ' . a:wincmd
        if winnr() == l:prev
            call s:HerdrFocus(a:dir)
        endif
    endfunction
    command! MultiplexerNavigateLeft call s:Navigate('h', 'left')
    command! MultiplexerNavigateDown call s:Navigate('j', 'down')
    command! MultiplexerNavigateUp call s:Navigate('k', 'up')
    command! MultiplexerNavigateRight call s:Navigate('l', 'right')
    nnoremap <silent><M-H> :MultiplexerNavigateLeft<cr>
    nnoremap <silent><M-J> :MultiplexerNavigateDown<cr>
    nnoremap <silent><M-K> :MultiplexerNavigateUp<cr>
    nnoremap <silent><M-L> :MultiplexerNavigateRight<cr>
    inoremap <silent><M-H> <C-o>:MultiplexerNavigateLeft<cr>
    inoremap <silent><M-J> <C-o>:MultiplexerNavigateDown<cr>
    inoremap <silent><M-K> <C-o>:MultiplexerNavigateUp<cr>
    inoremap <silent><M-L> <C-o>:MultiplexerNavigateRight<cr>
    if g:has_terminal
        tnoremap <silent><M-H> <C-\><C-n>:MultiplexerNavigateLeft<cr>
        tnoremap <silent><M-J> <C-\><C-n>:MultiplexerNavigateDown<cr>
        tnoremap <silent><M-K> <C-\><C-n>:MultiplexerNavigateUp<cr>
        tnoremap <silent><M-L> <C-\><C-n>:MultiplexerNavigateRight<cr>
        tnoremap <C-w><C-w> <C-\><C-n><C-w><C-w>
    endif
    " Self-report to herdr: it cannot track foreground processes on Windows,
    " so navigate.cmd checks this pane token to forward <M-H/J/K/L> into Vim.
    if !empty($HERDR_PANE_ID)
        function! s:HerdrReport(on) abort
            let l:herdr = empty($HERDR_BIN_PATH) ? 'herdr' : $HERDR_BIN_PATH
            let l:cmd = shellescape(l:herdr) . ' pane report-metadata '
                        \ . shellescape($HERDR_PANE_ID) . ' --source vim '
            let l:cmd .= a:on ? '--token vim-herdr-nav=1' : '--clear-token vim-herdr-nav'
            silent call system(l:cmd)
        endfunction
        augroup leovim_multiplexer
            autocmd VimEnter,FocusGained * call s:HerdrReport(1)
            autocmd VimLeavePre * call s:HerdrReport(0)
        augroup END
    endif
else
    nnoremap <M-H> <C-w><C-h>
    nnoremap <M-J> <C-w><C-j>
    nnoremap <M-K> <C-w><C-k>
    nnoremap <M-L> <C-w><C-l>
    inoremap <M-H> <C-o><C-w><C-h>
    inoremap <M-J> <C-o><C-w><C-j>
    inoremap <M-K> <C-o><C-w><C-k>
    inoremap <M-L> <C-o><C-w><C-l>
    if g:has_terminal
        tnoremap <M-H> <C-\><C-n><C-w><C-h>
        tnoremap <M-J> <C-\><C-n><C-w><C-j>
        tnoremap <M-K> <C-\><C-n><C-w><C-k>
        tnoremap <M-L> <C-\><C-n><C-w><C-l>
        tnoremap <C-w><C-h> <C-\><C-n><C-w><C-h>
        tnoremap <C-w><C-j> <C-\><C-n><C-w><C-j>
        tnoremap <C-w><C-k> <C-\><C-n><C-w><C-k>
        tnoremap <C-w><C-l> <C-\><C-n><C-w><C-l>
        tnoremap <C-w><C-w> <C-\><C-n><C-w><C-w>
    endif
endif

