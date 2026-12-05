if !exists('g:packs') || type(g:packs) != type([])
    let g:packs = []
endif

let g:leovim_whichkey = 1
let g:leovim_openmap = 1
" let g:nvim_treesitter_install = 1

" Optional feature packs. Normally put these in ~/.vimrc.opt.
" call pack#add('tags')
" call pack#add('web')
" call pack#add('wubi')
" call pack#add('pinyin')
" call pack#add('bioinfo')
" call pack#add('translate')

" call pack#add('r')
" call pack#add('c')
" call pack#add('go')
" call pack#add('rust')
" call pack#add('java')
" call pack#add('markdown')

" call pack#add('debug')

" Optional external editor / notebook settings.
" let g:jupynium_urls = ['localhost:9999/nbclassic']
" let g:floaterm_ai_programs = [
"     \ ["agy --dangerously-skip-permissions", "--wintype=vsplit --position=left --width=0.4"],
"     \ ["devin --permission-mode bypass", "--wintype=vsplit --position=left --width=0.4"],
"     \ ["omp", "--wintype=vsplit --position=left --width=0.4"],
"     \ ["pi", "--wintype=vsplit --position=left --width=0.4"],
"     \ ["codex --dangerously-bypass-approvals-and-sandbox", "--wintype=vsplit --position=left --width=0.4"],
"     \ ["claude --dangerously-skip-permissions", "--wintype=vsplit --position=left --width=0.4"],
"     \ ["zsh", "--wintype=vsplit --position=left --width=0.4", "SHELL"],
"     \ ]


if utils#is_win()
    if has('nvim')
        " let g:python3_host_prog='C:\\Python37\\python.exe'
        " let g:open_editor="code.exe"
        " let g:open_neovim="nvim.exe"
    else
        " In Vim, set pythonthreedll=C:\\Python37\\python37.dll or similar,
        " See :help +python3/dyn-stable.
    endif
    " let g:code_user_dir = 'C:\Users\Admin\AppData\Roaming\Code\User'
    " let g:trae_user_dir = 'C:\Users\Admin\AppData\Roaming\Trae\User'
    " let g:devin_user_dir = 'C:\Users\Admin\AppData\Roaming\Devin\User'
    " let g:qoder_user_dir = 'C:\Users\Admin\AppData\Roaming\Qoder\User'
    " let g:cursor_user_dir = 'C:\Users\Admin\AppData\Roaming\Cursor\User'
    " let g:positron_user_dir = 'C:\Users\Admin\AppData\Roaming\Positron\User'
elseif utils#is_unix()
    if has('nvim')
        " let g:python3_host_prog=exepath('python3')
        " let g:open_editor="code"
        " let g:open_neovim="nvim"
    else
        " In Vim,
        " set pythonthreedll=libpython3.10.so
        " use the shell command: ldconfig -p | grep libpython3 to find the library name.
        " See :help +python3/dyn-stable.
    endif
    " let g:code_user_dir = utils#expand("$HOME/.config/Code/User")
    " let g:trae_user_dir = utils#expand("$HOME/.config/Trae/User")
    " let g:devin_user_dir = utils#expand("$HOME/.config/Devin/User")
    " let g:qoder_user_dir = utils#expand("$HOME/.config/Qoder/User")
    " let g:cursor_user_dir = utils#expand("$HOME/.config/Cursor/User")
    " let g:positron_user_dir = utils#expand("$HOME/.config/Positron/User")
endif

" NOTE: visit https://ftp.gnu.org/pub/gnu/global/
" apt-get install libncurses5-dev
" yum install ncurses-devel
" wget https://ftp.gnu.org/pub/gnu/global/global-6.6.12.tar.gz && tar xvf global-6.6.12.tar.gz && cd global-6.6.12
" ./configure --prefix ~/.local/gtags && make && make install && cd ~/.local/gtags
" ./configure --prefix ~/.local/gtags --disable-gtagscscope && make && make install && cd ~/.local/gtags

" if executable('gtags') && utils#is_unix()
    " let $GTAGSCONF=utils#expand($HOME."/.local/gtags/share/gtags/gtags.conf")
" endif

" let g:vimtex_view_method = 'zathura'

" let g:header_field_author = ''
" let g:header_field_author_email = ''
" nnoremap <M-g>n :!git config user.name ""<Cr>:!git config user.email ""<Cr>
