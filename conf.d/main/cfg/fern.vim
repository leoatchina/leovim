" fern_open
augroup leovim_fern
    autocmd!
    autocmd BufEnter,FileType * if &filetype ==# 'fern' | setlocal nowinfixwidth | execute 'vertical resize ' . get(g:, 'sidebar_width', 36) | endif
    autocmd FileType fern,startify call glyph_palette#apply()
augroup END
function! FernOpen(type, ...) abort
    if !get(a:, 1, 0) && exists(':SymbolTreeClose') == 2
        silent! SymbolTreeClose
    endif
    if a:type == 'lcd'
        let l:dir = '.'
    elseif a:type == 'gitroot'
        let l:dir = git#root_dir()
    else
        let l:dir = utils#get_root_dir()
    endif
    let l:cmd = 'Fern ' . l:dir
    if !get(a:, 1, 0)
        let l:width = get(g:, 'sidebar_width', 36)
        let l:cmd .= printf(' -drawer -stay -width=%d -reveal=%%:p', l:width)
    endif
    execute l:cmd
endfunction
command! FernLCD call FernOpen('lcd', 1)
command! FernSideLCD call FernOpen('lcd')
command! FernSideGitRoot call FernOpen('gitroot')
command! FernSideGetRoot call FernOpen('getroot')
nnoremap <silent><leader>fl :FernSideLCD<Cr>
nnoremap <silent><leader>fg :FernSideGitRoot<Cr>
nnoremap <silent><leader>fr :FernSideGetRoot<Cr>
" ---------------
" fzf
" ---------------
function! Fern_mapping_fzf_customize_option(spec)
    let a:spec.options .= ' --multi'
    if exists('*fzf#vim#with_preview')
        return fzf#vim#with_preview(a:spec)
    else
        return a:spec
    endif
endfunction
function! Fern_mapping_fzf_before_all(dict)
    if !len(a:dict.lines)
        return
    endif
    return a:dict.fern_helper.async.update_marks([])
endfunction
function! s:reveal(dict)
    execute "Fern . -opener=edit/split -stay -reveal=%:p"
    execute "normal \<Plug>(fern-action-mark:set)"
endfunction
let g:Fern_mapping_fzf_file_sink = function('s:reveal')
let g:Fern_mapping_fzf_dir_sink = function('s:reveal')
