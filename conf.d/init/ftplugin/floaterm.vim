setlocal statusline=
augroup leovim_ft_floaterm
    autocmd! * <buffer>
    autocmd BufEnter <buffer> call lightline#disable()
    autocmd BufLeave <buffer> call lightline#enable() | call lightline#update()
augroup END
