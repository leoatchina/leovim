setlocal nonu
setlocal nornu
" preview
nmap <silent><buffer>p      <Plug>(fern-action-preview:toggle)
nmap <silent><buffer><C-p>  <Plug>(fern-action-preview:auto:toggle)
nnoremap <silent><buffer><C-e> :<C-u>call fern_preview#scroll_down()<CR>
nnoremap <silent><buffer><C-y> :<C-u>call fern_preview#scroll_up()<CR>
