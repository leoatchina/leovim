augroup leovim_leaderf
    autocmd!
augroup END

let g:Lf_ShortcutF = '<leader>fp'
let g:Lf_RootMarkers  = g:root_patterns
let g:Lf_DefaultMode  = 'Regex'
let g:Lf_ReverseOrder = 0
let g:Lf_NoChdir      = 1
let g:Lf_QuickSelect  = 0
let g:Lf_PythonVersion = get(g:, 'Lf_PythonVersion', float2nr(g:python_version))
let g:Lf_WorkingDirectoryMode = 'AF'
" icons
if pack#installed('nvim-web-devicons') || pack#installed('vim-devicons')
    let g:Lf_ShowDevIcons = 1
else
    let g:Lf_ShowDevIcons = 0
endif
" popup
if g:has_popup_floating
    highlight Lf_hl_popupBorder guifg=#ffffff guibg=#021316
    let g:Lf_WindowPosition = 'popup'
    let g:Lf_PopupColorscheme = 'default'
    let g:Lf_PopupShowBorder = 1
    let g:Lf_PopupBorders = ["─","│","─","│","┌","┐","┘","└"]
    let g:Lf_PopupHeight    = 0.7
    let g:Lf_PreviewInPopup = 1
    function s:Lf_Preview_Position()
        if &columns > &lines * 3
            let g:Lf_PopupWidth = 0.5
            let g:Lf_PopupPosition = [12, 0]
            let g:Lf_PopupPreviewPosition = 'right'
        else
            let g:Lf_PopupWidth = 0.8
            let g:Lf_PopupPosition = [20, 0]
            let g:Lf_PopupPreviewPosition = 'top'
        endif
    endfunction
    call s:Lf_Preview_Position()
    augroup leovim_leaderf
        au VimResized * call s:Lf_Preview_Position()
    augroup END
else
    let g:Lf_PreviewPosition = 'top'
    let g:Lf_WindowPosition = 'bottom'
endif
let g:Lf_PreviewResult = {
            \ 'Buffer': 1,
            \ 'Tab': 1,
            \ 'Colorscheme': 1,
            \ 'File': 1,
            \ 'Mru': 1,
            \ 'Rg': 1,
            \ 'Function': 1,
            \ 'Line': 1,
            \ 'BufTag': 1,
            \ 'Tag': 1,
            \ 'Gtags': 1,
            \ }
function! s:ZFIgnore_LeaderF()
    let ignore = ZFIgnoreGet()
    let g:Lf_WildIgnore = {'file' : ignore['file'], 'dir' : ignore['dir'] + g:root_patterns}
endfunction
augroup leovim_leaderf
    autocmd User ZFIgnoreOnUpdate call s:ZFIgnore_LeaderF()
augroup END
" command_map
let g:Lf_CommandMap = {
            \ '<C-p>': ['<C-g>'],
            \ '<C-f>': ['<C-e>'],
            \ '<BS>': ['<BS>', '<C-h>'],
            \ '<Up>': ['<C-p>'],
            \ '<Down>': ['<C-n>'],
            \ '<C-Up>': ['<Up>', '<C-b>'],
            \ '<C-Down>': ['<Down>', '<C-f>'],
            \ '<C-v>': ['<C-v>', '<C-y>'],
            \ '<ESC>': ['<ESC>', '<C-c>', '<C-a>'],
            \ }
let g:Lf_NormalCommandMap = {
            \ "*":{
            \   "v": "<C-]>",
            \   "x": "<C-x>",
            \   "t": "<C-t>"
            \ },
            \ "File": {
            \   "q": "<Esc>",
            \   "a": "<C-A>",
            \   "<Esc>": "<C-W>"
            \ },
            \ "Buffer": {},
            \ "Mru":    {},
            \ "Tag":    {},
            \ "BufTag": {},
            \ "Function": {},
            \ "Line":   {},
            \ "History":{},
            \ "Help":   {},
            \ "Rg":     {},
            \ "Gtags":  {},
            \ "Colorscheme": {}
            \ }
" git
let g:Lf_GitKeyMap = extend({
            \ 'previous_change': ',g',
            \ 'next_change': ';g',
            \ 'edit_file': '<CR>',
            \ 'open_navigation': '<',
            \ 'stage_unstage_hunk': 's',
            \ 'stage_unstage_all_hunk': 'S',
            \ 'discard_hunk': 'd',
            \ 'discard_hunk_no_prompt': 'D',
            \ 'diff_get_ours': '<leader>1',
            \ 'diff_get_base': '<leader>2',
            \ 'diff_get_theirs': '<leader>3',
            \ }, get(g:, 'Lf_GitKeyMap', {}))
" gtags
let g:Lf_Global = "global"
let g:Lf_Gtags = "gtags"
" LeaderF's default MRU hook expands <afile> on [No Name] buffers.
" Keep the hook, but skip buffers without a real file name.
let g:Lf_MruEnable = 0
augroup LeaderF_Mru
    autocmd!
    autocmd BufEnter,BufWritePost * if bufname('%') !=# '' && &buftype ==# '' |
                \ call lfMru#record(fnamemodify(bufname('%'), ':p')) |
                \ call lfMru#recordBuffer(bufnr('%'))
augroup END
nnoremap <leader>F :Leaderf
nnoremap <silent><leader>L :Leaderf --recall<Cr>
nnoremap <silent><leader>; :Leaderf --next<Cr>
nnoremap <silent><leader>, :Leaderf --previous<Cr>
nnoremap <silent><M-k><M-l> :LeaderfSelf<Cr>
