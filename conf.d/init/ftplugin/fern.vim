setlocal nonu
setlocal nornu
" preview
nmap <silent><buffer>p      <Plug>(fern-action-preview:toggle)
nmap <silent><buffer><C-p>  <Plug>(fern-action-preview:auto:toggle)
" Without a preview, Ctrl-F does nothing and Ctrl-B closes the left sidebar.
nmap <silent><buffer><expr><C-f> fern_preview#smart_preview("\<Plug>(fern-action-preview:scroll:down:half)", '')
nmap <silent><buffer><expr><C-b> fern_preview#smart_preview("\<Plug>(fern-action-preview:scroll:up:half)", ":\<C-u>call sidebar#close_side('left')\<CR>")
