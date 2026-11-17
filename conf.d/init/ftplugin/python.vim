setlocal commentstring=#\ %s
augroup leovim_ft_python
    autocmd! * <buffer>
    autocmd BufWritePre <buffer> :%retab
augroup END
if pack#installed('vim-quickui')
    nnoremap <buffer>gm :call quickui#tools#python_help("")<Cr>
endif
inoremap <buffer><M-r>  # %%
inoremap <buffer><Esc>a # %%
inoremap <buffer><M-e>  # STEP
inoremap <buffer><Esc>e # STEP
inoremap <buffer><M-m>  # In[]<Left>
inoremap <buffer><Esc>m # In[]<Left>
inoremap <buffer>>> ->
