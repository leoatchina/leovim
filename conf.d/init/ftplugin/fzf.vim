setlocal laststatus=0 noshowmode noruler
augroup leovim_ft_fzf
    autocmd! * <buffer>
    autocmd BufLeave <buffer> set laststatus=2 showmode ruler
augroup END
tnoremap <buffer><C-j> <Down>
tnoremap <buffer><C-k> <Up>
tnoremap <buffer><C-n> <Nop>
tnoremap <buffer><C-p> <Nop>
