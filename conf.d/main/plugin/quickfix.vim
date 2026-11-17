if !has('quickfix') || utils#is_vscode()
    finish
endif
augroup leovim_quickfix
    autocmd!
augroup END

function! s:loc_exists()
    return len(getloclist(0)) > 0
endfunction
function! s:qf_exists()
    return len(getqflist()) > 0
endfunction
" open close
function! s:open_close_qfloc(buftype, type) abort
    let buftype = a:buftype
    let type = a:type
    if type < 0
        let type = 0
    endif
    if type > 2
        let type = 2
    endif
    if type < 2
        if s:qf_exists() && buftype == "qf"
            cclose
            return
        elseif s:loc_exists()
            lclose
            return
        endif
    endif
    if type > 0
        let curr_win = winnr()
        if buftype == 'qf'
            let qflist = getqflist()
            if len(qflist) == 0
                echom "No Quickfix"
            else
                copen
            endif
        else
            let loclist = getloclist(0)
            if len(loclist) == 0
                echom "No LocList"
            else
                lopen
            endif
        endif
        execute curr_win . 'wincmd w'
        sleep 100m
    endif
endfunction
command! QuickfixClose  call s:open_close_qfloc('qf', 0)
command! QuickfixToggle call s:open_close_qfloc('qf', 1)
command! QuickfixOpen   call s:open_close_qfloc('qf', 2)
command! LoclistClose  call s:open_close_qfloc('loc', 0)
command! LoclistToggle call s:open_close_qfloc('loc', 1)
command! LoclistOpen   call s:open_close_qfloc('loc', 2)
" quickfix toggle
nnoremap <silent><M-,> :QuickfixToggle<Cr>
nnoremap <silent><M-;> :LoclistToggle<Cr>
if g:has_terminal
    tnoremap <silent><M-,> <C-\><C-n>:QuickfixToggle<Cr>
    tnoremap <silent><M-;> <C-\><C-n>:LoclistToggle<Cr>
endif
if pack#installed_snacks()
    function! s:snacks_qf_loc()
        if s:loc_exists()
            lclose
            lua Snacks.picker.loclist()
        elseif s:qf_exists()
            cclose
            lua Snacks.picker.qflist()
        endif
    endfunction
    command! OpenQfLoc call s:snacks_qf_loc()
elseif pack#installed_fuzzbox()
    function! s:fuzzbox_qf_loc()
        if s:loc_exists()
            lclose
            FuzzyLoclist
        elseif s:qf_exists()
            cclose
            FuzzyQuickfix
        endif
    endfunction
    command! OpenQfLoc call s:fuzzbox_qf_loc()
elseif pack#installed_leaderf()
    function! s:leaderf_qf_loc()
        if s:loc_exists()
            lclose
            LeaderfLocList
        elseif s:qf_exists()
            cclose
            LeaderfQuickFix
        endif
    endfunction
    command! OpenQfLoc call s:leaderf_qf_loc()
else
    command! OpenQfLoc call fzf#open_qfloc()
endif
nnoremap <silent><M-:> :OpenQfLoc<Cr>
" ----------------------------
" bqf
" ----------------------------
if pack#installed('nvim-bqf')
    hi default link BqfPreviewFloat Normal
    hi default link BqfPreviewBorder Normal
    hi default link BqfPreviewCursor Cursor
    hi default link BqfPreviewRange IncSearch
    hi link BqfPreviewRange Search
    hi default BqfSign ctermfg=14 guifg=Cyan
    hi BqfPreviewBorder guifg=#50a14f ctermfg=71
    augroup LeoBqf
        autocmd!
        autocmd User nvim-bqf lua require("cfg/bqf")
    augroup END
endif
" ----------------------------
" quickfix
" ----------------------------
if pack#installed('vim-qf')
    let g:qf_statusline = {}
    let g:qf_statusline.before = '%<\ '
    let g:qf_statusline.after = '\ %f%=%l\/%-6L\ \ \ \ \'
elseif exists('&quickfixtextfunc')
    function! quickfix#format(info)
        let qflist = a:info.quickfix ? getqflist({'id': a:info.id, 'items': 1}).items : getloclist(a:info.winid, {'id': a:info.id, 'items': 1}).items
        let qflist = map(qflist,
                    \ 'extend(v:val, {"filename" : bufname(v:val.bufnr)})')
        let prefix_len = 2 + max(map(copy(qflist),
                    \ 'strchars(v:val.filename . v:val.lnum)'))
        let fmt = '%-' . prefix_len . 's' . '%s'
        return map(qflist,
                    \ 'printf(fmt, v:val.filename . "|" . v:val.lnum, "|" . v:val.text)')
    endfunction
    set quickfixtextfunc=quickfix#format
else
    function! quickfix#format()
        let qflist = map(getqflist(),
                    \ 'extend(v:val, {"filename" : bufname(v:val.bufnr)})')
        let prefix_len = 2 + max(map(copy(qflist),
                    \ 'strchars(v:val.filename . v:val.lnum)'))
        let fmt = '%-' . prefix_len . 's' . '%s'
        setlocal modifiable
        call setline('1', map(qflist,
                    \ 'printf(fmt, v:val.filename . "|" . v:val.lnum, "|" . v:val.text)'))
        setlocal nomodifiable nomodified
    endfunction
    augroup leovim_quickfix
        autocmd BufReadPost quickfix call quickfix#format()
    augroup END
endif
