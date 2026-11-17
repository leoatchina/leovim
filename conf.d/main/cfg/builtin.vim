augroup leovim_builtin
    autocmd!
augroup END

set autocomplete
set completeopt=popup,menuone,noselect
" ============================================================
" 点号后自动触发 omnifunc（如 os.path.isf）
" ============================================================
function! s:DotOmni() abort
    if &omnifunc == ''
        return
    endif
    " 如果已经在 omni 补全模式中，不要重复触发
    if pumvisible() && complete_info(['mode']).mode ==# 'omni'
        return
    endif
    let line = getline('.')->strpart(0, col('.') - 1)
    let ft = &filetype
    let trigger = 0
    let anchor = ''
    " 默认：匹配 obj. 或 obj.prop（要求点号前有标识符，避免 .class 误触发）
    if line =~ '\k\+\.\k*$'
        let trigger = 1
        let anchor = matchstr(line, '\k\+\.\ze\k*$')
    endif
    " C/C++：额外支持 ptr-> 与 ns:: 形式
    if !trigger && ft =~# '^\%(c\|cpp\|objc\|objcpp\)$' && line =~ '\k\+\%(->\|::\)\k*$'
        let trigger = 1
        let anchor = matchstr(line, '\k\+\%(->\|::\)\ze\k*$')
    endif
    " Lua/Vim：额外支持 method: 形式
    if !trigger && ft =~# '^\%(lua\|vim\)$' && line =~ '\k\+:\k*$'
        let trigger = 1
        let anchor = matchstr(line, '\k\+:\ze\k*$')
    endif
    if trigger
        " 同一访问链只触发一次，避免 TextChangedI 下连续输入反复触发
        if get(b:, 'dotomni_last_anchor', '') ==# anchor
            return
        endif
        let b:dotomni_last_anchor = anchor
        " 先关闭现有菜单，再一次性触发 omni；使用 i 标志优先入队避免被抢占
        let l:omni_keys = (pumvisible() ? "\<C-e>" : '') . "\<C-x>\<C-o>"
        call feedkeys(l:omni_keys, 'ni')
    else
        let b:dotomni_last_anchor = ''
    endif
endfunction

augroup leovim_builtin
    autocmd TextChangedI *.py,*.lua,*.vim,*.sh,*.bash,*.zsh,*.rb,*.pl,*.c,*.h,*.cpp,*.hpp,*.cc,*.hh,*.html,*.htm,*.xhtml,*.xml,*.css,*.js,*.ts,*.json,*.sql,*.tex call <SID>DotOmni()
augroup END

if pack#planned('vim-vsnip')
    set complete=.,w,b,u,o,k,Fvsnip#completefunc
    imap <expr><silent><Tab> pumvisible() ? "\<C-n>" : "\<Tab>"
    imap <expr><silent><S-Tab> pumvisible() ? "\<C-p>" : "\<C-h>"
    " NOTE: 必须用 imap（递归），<expr> 返回 <Plug> 才会被再次映射；
    " inoremap 的返回值不再走映射，会把 <Plug>(...) 字面插入 buffer
    imap <expr><silent><Cr> vsnip#expandable() ? "\<Plug>(vsnip-expand)"
                \ : vsnip#jumpable(1) ? "\<Plug>(vsnip-jump-next)"
                \ : pumvisible() && complete_info().selected >= 0 ? "\<C-y>"
                \ : "\<Cr>"
    smap <expr><silent><Tab> vsnip#jumpable(1) ? "\<Plug>(vsnip-jump-next)" : "\<Tab>"
else
    set complete=.,w,b,u,o,k
    inoremap <expr><Tab> pumvisible() ? "\<C-n>" : "\<Tab>"
    inoremap <expr><S-Tab> pumvisible() ? "\<C-p>" : "\<S-Tab>"
    inoremap <expr><Cr> pumvisible() ?
            \ (complete_info(['selected']).selected >= 0 ? "\<C-y>" : "\<C-e>")
            \ : "\<Cr>"
    snoremap <expr><Cr> pumvisible() ? "\<C-y>" : "\<Tab>"
endif
