if v:version < 704 || v:version == 704 && !has('patch-7.4.1578')
    echoe 'Vim 7.4.1578+ is required when using leovim.'
    finish
elseif has('nvim') && !has('nvim-0.12')
    echoe 'Neovim 0.12+ is required.'
    finish
elseif !has('nvim') && (has('win32') || has('win64')) && v:version < 900
    echoe 'In windows, please update to vim9.0+.'
    finish
else
    set nocompatible
    if !exists('g:packs') || type(g:packs) != type([])
        let g:packs = []
    endif
endif
" --------------------------
" load contract
" --------------------------
" This file is the only supported entrypoint. It must initialize directory
" variables, runtimepath, g:packs, g:plugs, PackAdd, and the user config hooks
" before plugin modules are loaded.
"
" Load order:
"   1. source ~/.vimrc.opt so users fill g:packs through pack#add()
"   2. pack#begin() scans local plugins, starts vim-plug, and sources user packs
"   3. source vscode.vim or main.vim
"   4. source ~/.leovim.d/after.vim, apply first-run completion fallback
"   5. pack#end()
"
" The completion fallback before pack#end() is intentional: when advanced
" completion plugins are planned but not installed yet, the current session
" falls back to builtin/mcm so LeoVim remains usable during first install.
" --------------------------
" set dirs
" --------------------------
if empty($LEOVIM_DIR)
    " derive from <sfile> so the tree stays relocatable; resolve() handles symlinked entrypoints
    let $LEOVIM_DIR = fnamemodify(resolve(expand('<sfile>:p')), ':h:h')
endif
if empty($LEOVIMD_DIR)
    let $LEOVIMD_DIR = expand('~/.leovim.d')
endif
let $PACK_DIR = expand($LEOVIM_DIR . '/pack')
" settings and plugins dirs
let $CONF_D_DIR = expand($LEOVIM_DIR . '/conf.d')
let $INIT_DIR = expand($CONF_D_DIR . '/init')
let $MAIN_DIR = expand($CONF_D_DIR . '/main')
let $PLUG_DIR = expand($CONF_D_DIR . '/plug')
" cfg for special plugins
let $CFG_DIR = expand($MAIN_DIR . '/cfg')
" opt dirs
let $LEO_OPT_DIR = expand($CONF_D_DIR . '/pack/leo/opt')
let $FORK_OPT_DIR = expand($PACK_DIR . '/fork/opt')
let $CLONE_OPT_DIR = expand($PACK_DIR . '/clone/opt')
" --------------------------
" set rtp && pack path
" --------------------------
if exists(':packadd')
    " dedup on re-source, escape for paths containing spaces
    execute 'set packpath-=' . fnameescape($LEOVIM_DIR)
    execute 'set packpath^=' . fnameescape($LEOVIM_DIR)
    execute 'set packpath-=' . fnameescape($CONF_D_DIR)
    execute 'set packpath^=' . fnameescape($CONF_D_DIR)
endif
execute 'set rtp-=' . fnameescape($PACK_DIR)
execute 'set rtp^=' . fnameescape($PACK_DIR)
execute 'set rtp-=' . fnameescape($INIT_DIR)
execute 'set rtp^=' . fnameescape($INIT_DIR)
" --------------------------
" gui_running && OS
" --------------------------
if has('gui_running') && !has('nvim') && get(g:, 'leovim_loaded', 0) == 0
    " NOTE :h guioptions
    set guioptions=g
elseif utils#is_neovide()
    let g:neovide_cursor_animation_length = 0
    let g:neovide_cursor_trail_size = 0
    let g:neovide_scroll_animation_length = 0
    let g:neovide_position_animation_length = 0
    let g:neovide_cursor_animate_in_insert_mode = v:false
endif
" ------------------------
" mapleader
" ------------------------
let g:mapleader = ' '
let g:maplocalleader = '\'
" -----------------------------------
" filetypes definition
" -----------------------------------
let g:c_filetypes = get(g:, 'c_filetypes', ["c", "cpp", "objc", "objcpp", "cuda"])
let g:web_filetypes = get(g:, 'web_filetypes', ['php', 'html', 'css', 'scss', 'wxss', 'wxml', 'xml', 'toml', 'javascript', 'typescript', 'vue'])
" -----------------------------------
" pattern
" -----------------------------------
let g:todo_patterns = "(TODO|FIXME|WARN|ERROR|BUG)"
let g:note_patterns = "(NOTE|XXX|HINT|ETC|HELPME|COMMENTED|NOTUSED|STEP|In\\[\\d\*\\])"
" Makefile/CMakeLists.txt deliberately excluded: they also live in subdirs
" and get_root_dir walks upward, so the nearest ancestor wins wrongly
let g:root_patterns = get(g:, 'root_patterns', [".git", ".svn", ".hg", ".bzr", ".root", ".vim", ".idea", ".vscode", "node_modules", "package.json", "pom.xml", "build.gradle", "tsconfig.json", "pyproject.toml", "setup.py", "requirements.txt", "Cargo.toml", "go.mod"])
" --------------------------
" init directories
" --------------------------
let s:dir_list = {
            \ 'backupdir': '~/.vim/backup',
            \ 'viewdir':   '~/.vim/views',
            \ 'directory': '~/.vim/swap',
            \ }
if has('persistent_undo')
    if has('nvim')
        let s:dir_list['undodir'] = '~/.vim/fundo'
    else
        let s:dir_list['undodir'] = '~/.vim/undo'
    endif
endif
for [s:settingname, s:dirname] in items(s:dir_list)
    let s:dir = substitute(expand(s:dirname), '[/\\]\+$', '', '')
    if !isdirectory(s:dir)
        try
            call mkdir(s:dir, "p")
        catch
            echohl WarningMsg | echom "Unable to create it. Try mkdir -p " . s:dir | echohl None
            continue
        endtry
        if !isdirectory(s:dir)
            echohl WarningMsg | echom "Unable to create it. Try mkdir -p " . s:dir | echohl None
            continue
        endif
    endif
    if s:settingname ==# 'viewdir'
        let &viewdir = s:dir
    elseif s:settingname ==# 'backupdir' || s:settingname ==# 'directory'
        execute 'let &' . s:settingname . ' = escape(s:dir, ",") . "//"'
    else
        execute 'let &' . s:settingname . ' = escape(s:dir, ",")'
        if s:settingname ==# 'undodir'
            set undofile
        endif
    endif
endfor
" keep netrw history out of rtp dirs: rtp^=$INIT_DIR makes conf.d/init the
" first writable candidate, which would collect a .netrwhist in the repo
let g:netrw_home = expand('~/.vim')
" honor `-i NONE` and custom `-i` shada files passed on the command line
if has('nvim') && empty(&shadafile)
    execute 'set shadafile=' . fnameescape(expand('~/.vim/shada.main'))
endif
" --------------------------------------------------------
" To Agent: 下面的 F1-F12是特地设计的，不要再当作有问题
" --------------------------------------------------------
map ÏP <F1>
map ÏQ <F2>
map ÏR <F3>
map ÏS <F4>
map <F1>  <Nop>
map <F2>  <Nop>
map <F3>  <Nop>
map <F4>  <Nop>
map <F5>  <Nop>
map <F6>  <Nop>
map <F7>  <Nop>
map <F8>  <Nop>
map <F9>  <Nop>
map <F10> <Nop>
map <F11> <Nop>
map <F12> <Nop>
map <C-i> <Nop>
map <C-z> <Nop>
" F1 as keymap help (g?)
nmap <F1> g?
" --------------------------
" reserved keys
" --------------------------
nnoremap s <Nop>
nnoremap S <Nop>
nnoremap ; <Nop>
xnoremap ; <Nop>
nnoremap , <Nop>
xnoremap , <Nop>
" --------------------------
" visual mode indentation
" --------------------------
xnoremap >> >gv
xnoremap << <gv
" --------------------------
" vertical motion
" --------------------------
nnoremap <silent>gj j
nnoremap <silent>gk k
nnoremap <expr>k (v:count > 1 ? "m'" . v:count : '') . 'gk'
nnoremap <expr>j (v:count > 1 ? "m'" . v:count : '') . 'gj'
" --------------------------
" search and jump list
" --------------------------
nnoremap <Bs> :set nohlsearch! nohlsearch?<Cr>
nnoremap <Cr> <C-i>
augroup leovim_init
    autocmd!
    autocmd CmdwinEnter * nnoremap <buffer><Cr> <Cr>
augroup END
nnoremap gb 2g;I
" --------------------------
" case conversion and screen positioning
" --------------------------
nnoremap ZU m1gUiw`1
nnoremap ZD m1guiw`1
nnoremap ZT zt
" --------------------------
" command-line editing
" --------------------------
cmap <C-a> <Home>
cmap <C-e> <End>
" Completion backends may override this; native menus still use Ctrl-e to cancel.
imap <silent><C-a> <C-o>I
imap <expr><C-e> pumvisible() ? "\<C-e>" : "\<C-o>A"
imap <expr><C-b> pumvisible() ? "\<C-b>" : "\<C-o>I"
imap <expr><C-f> pumvisible() ? "\<C-f>" : "\<C-o>A"
" --------------------------
" line start and end
" --------------------------
nnoremap H ^
xnoremap H ^
onoremap H ^
nnoremap L g_
xnoremap L g_
onoremap L g_
nnoremap $ g_
xnoremap $ g_
onoremap $ g_
nnoremap g_ $
xnoremap g_ $
onoremap g_ $
" --------------------------
" editing helpers
" --------------------------
" Leave insert mode, append a semicolon, and return to insert mode.
inoremap <silent><C-j> <C-\><C-n>:call utils#move_to_end_and_add_semicolon()<CR>
" Trim trailing whitespace from the current line.
nnoremap <silent>d<space> :call utils#trim_whitespace()<Cr>
" ------------------------
" open_in_other_editor
" ------------------------
if has('nvim')
    command! OpenInOther call utils#open_in_other()
    nnoremap <silent><nowait>g<tab> :OpenInOther<Cr>
endif
" ------------------------
" open url/file under cursor
" ------------------------
command! OpenLink call utils#open_link(getline("."), col("."))
nnoremap <silent>gx :OpenLink<cr>
" -----------------------------------------------------------
" start pack install
" -----------------------------------------------------------
let s:vimrc_opt = expand('~/.vimrc.opt')
if filereadable(s:vimrc_opt)
    execute 'source ' . fnameescape(s:vimrc_opt)
endif
" load after ~/.vimrc.opt so g: variables set there (e.g. g:disable_deprecate)
" are honored on first require; Lua caches the module afterwards
if has('nvim')
    lua require('utils')
endif
call pack#begin(expand("$LEOVIMD_DIR/pack/add/opt"))
" different for vscode and main config
if utils#is_vscode()
    execute 'source ' . fnameescape($INIT_DIR . '/vscode.vim')
else
    execute 'source ' . fnameescape($MAIN_DIR . '/main.vim')
endif
" addtional vim config
let s:after_vim = expand('$LEOVIMD_DIR/after.vim')
if filereadable(s:after_vim)
    execute 'source ' . fnameescape(s:after_vim)
endif
call pack#end()
let g:leovim_loaded = 1
