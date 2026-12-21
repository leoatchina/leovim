if v:version < 704 || v:version == 704 && !has('patch-7.4.1689')
    echoe 'Vim 7.4.1689+ is required when using leovim.'
    finish
elseif has('nvim') && !has('nvim-0.12')
    echoe 'Neovim 0.12+ is required.'
    finish
elseif !has('nvim') && (has('win32') || has('win64')) && v:version < 900
    echoe 'In windows, please update to vim9.0+.'
    finish
endif
" --------------------------
" load contract
" --------------------------
" This file is the only supported entrypoint. It must initialize directory
" variables, runtimepath, g:packs, g:plugs, and PackAdd before plugin modules
" are loaded.
"
" Load order:
"   1. pack#begin() scans local opt plugins and starts vim-plug
"   2. source ~/.vimrc.opt so users fill g:packs (or declare PackAdd)
"   3. source common.vim (vscode) or main.vim (main.vim ends with completion fallback)
"   4. pack#end()
"   5. in vscode, source vscode.vim on VimEnter (after plugin/*.vim) so vscode maps win
"
" The completion fallback before pack#end() is intentional: when advanced
" completion plugins are planned but not installed yet, the current session
" falls back to builtin/mcm so LeoVim remains usable during first install.
" --------------------------
" set dirs
" --------------------------
set nocompatible
if get(g:, 'leovim_loaded', 0) == 0
    if has('nvim')
        " bytecode-cache lua modules before the first require()
        lua vim.loader.enable()
    endif
    " derive from <sfile> so the tree stays relocatable; resolve() handles symlinked entrypoints
    let $LEOVIM_DIR = fnamemodify(resolve(expand('<sfile>:p')), ':h:h')
    let $LEOVIM_DIR = substitute($LEOVIM_DIR, '[/\\]\+$', '', '')
    let $LEOVIMD_DIR = substitute(expand('~/.leovim.d'), '[/\\]\+$', '', '')
    let $LEOVIM_PACK_DIR = $LEOVIM_DIR . '/pack'
    " settings and plugins dirs
    let $LEOVIM_CONF_DIR = $LEOVIM_DIR . '/conf.d'
    let $LEOVIM_INIT_DIR = $LEOVIM_CONF_DIR . '/init'
    let $LEOVIM_MAIN_DIR = $LEOVIM_CONF_DIR . '/main'
    let $LEOVIM_PLUG_DIR = $LEOVIM_CONF_DIR . '/plug'
    " cfg for special plugins
    let $LEOVIM_CFG_DIR = $LEOVIM_MAIN_DIR . '/cfg'
    " opt dirs
    let $LEOVIM_LEO_OPT_DIR = $LEOVIM_CONF_DIR . '/pack/leo/opt'
    let $LEOVIM_FORK_OPT_DIR = $LEOVIM_PACK_DIR . '/fork/opt'
    let $LEOVIM_CLONE_OPT_DIR = $LEOVIM_PACK_DIR . '/clone/opt'
    " --------------------------
    " set rtp && pack path
    " --------------------------
    " rtp/packpath are comma-separated options: escape space, comma and
    " backslash (fnameescape() would leave ',' unescaped and split the path)
    if exists(':packadd')
        " dedup on re-source
        execute 'set packpath^=' . escape($LEOVIM_DIR, ' ,\')
        execute 'set packpath^=' . escape($LEOVIM_CONF_DIR, ' ,\')
    endif
    execute 'set rtp^=' . escape($LEOVIM_PACK_DIR, ' ,\')
    execute 'set rtp^=' . escape($LEOVIM_INIT_DIR, ' ,\')
endif
if !exists('g:packs') || type(g:packs) != type([])
    let g:packs = []
endif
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
let g:mapleader = get(g:, 'mapleader', ' ')
let g:maplocalleader = get(g:, 'maplocalleader', '\')
" -----------------------------------
" filetypes definition
" -----------------------------------
let g:c_filetypes = get(g:, 'c_filetypes', ["c", "cpp", "objc", "objcpp", "cuda"])
let g:web_filetypes = get(g:, 'web_filetypes', ['php', 'html', 'css', 'scss', 'wxss', 'wxml', 'xml', 'javascript', 'typescript', 'vue'])
" -----------------------------------
" pattern
" -----------------------------------
let g:todo_patterns = get(g:, 'todo_patterns', '(TODO|FIXME|WARN|ERROR|BUG)')
let g:note_patterns = get(g:, 'note_patterns', '(NOTE|XXX|HINT|ETC|HELPME|COMMENTED|NOTUSED|STEP|In\[\d*\])')
" Makefile/CMakeLists.txt deliberately excluded: they also live in subdirs
" and get_root_dir walks upward, so the nearest ancestor wins wrongly
let g:root_patterns = get(g:, 'root_patterns', [".git", ".svn", ".hg", ".bzr", ".root", ".vim", ".idea", ".vscode", "node_modules", "package.json", "pom.xml", "build.gradle", "tsconfig.json", "pyproject.toml", "setup.py", "requirements.txt", "Cargo.toml", "go.mod"])
" --------------------------
" init directories
" --------------------------
" vscode-neovim owns persistence itself; skip backup/view/swap/undo/shada dirs
if !utils#is_vscode()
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
    " keep netrw history out of rtp dirs: rtp^=$LEOVIM_INIT_DIR makes conf.d/init
    " the first writable candidate, which would collect a .netrwhist in the repo
    let g:netrw_home = expand('~/.vim')
    " honor `-i NONE` and custom `-i` shada files passed on the command line
    if has('nvim') && empty(&shadafile)
        let &shadafile = expand('~/.vim/shada.main')
    endif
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
" F1 as keymap help (g?); no-op when g? is unmapped so builtin ROT13 doesn't fire
nmap <expr><F1> empty(maparg('g?', 'n')) ? '' : 'g?'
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
nnoremap <expr>k v:count == 0 ? 'gk' : (v:count > 1 ? "m'" . v:count : '') . 'k'
nnoremap <expr>j v:count == 0 ? 'gj' : (v:count > 1 ? "m'" . v:count : '') . 'j'
" --------------------------
" search and jump list
" --------------------------
nnoremap <Bs> :set nohlsearch! nohlsearch?<Cr>
" passthrough <Cr> in quickfix/prompt windows and the cmdline window;
" bare || can't appear in an <expr> rhs ('|' splits commands), hence a function
function! s:cr_passthrough() abort
    return index(['quickfix', 'prompt'], &buftype) >= 0 || !empty(getcmdwintype())
endfunction
nnoremap <expr><Cr> <SID>cr_passthrough() ? "\<Cr>" : "\<C-i>"
nnoremap gb 2g;I
" --------------------------
" case conversion and screen positioning
" --------------------------
nnoremap <silent>ZU :<C-u>call utils#convert_word_case('gU')<Cr>
nnoremap <silent>ZD :<C-u>call utils#convert_word_case('gu')<Cr>
nnoremap ZT zt
" --------------------------
" command-line editing
" --------------------------
cnoremap <C-a> <Home>
cnoremap <C-e> <End>
" Completion backends may override this; native menus still use Ctrl-e to cancel.
inoremap <silent><C-a> <C-o>I
inoremap <expr><C-e> pumvisible() ? "\<C-e>" : "\<C-o>A"
inoremap <expr><C-b> pumvisible() ? "\<PageUp>" : "\<C-o>I"
inoremap <expr><C-f> pumvisible() ? "\<PageDown>" : "\<C-o>A"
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
" Trim trailing whitespace in the whole buffer.
nnoremap <silent>d<space> :call utils#trim_whitespace()<Cr>
" ------------------------
" open url/file under cursor
" ------------------------
command! OpenLink call utils#open_link(getline("."), col("."))
nnoremap <silent>gx :OpenLink<cr>
" -----------------------------------------------------------
" start pack install
" -----------------------------------------------------------
call pack#begin(expand("$LEOVIMD_DIR/pack/add/opt"))
let s:vimrc_opt = expand('~/.vimrc.opt')
if filereadable(s:vimrc_opt)
    execute 'source ' . fnameescape(s:vimrc_opt)
endif
" load after ~/.vimrc.opt so g: variables set there (e.g. g:disable_deprecate)
" are honored on first require; Lua caches the module afterwards
if has('nvim')
    " open_in_other_editor
    command! OpenInOther call utils#open_in_other()
    nnoremap <silent><nowait>g<tab> :OpenInOther<Cr>
    lua require('utils')
endif
" different for vscode and main config
if utils#is_vscode()
    execute 'source ' . fnameescape($LEOVIM_PLUG_DIR . '/common.vim')
else
    execute 'source ' . fnameescape($LEOVIM_MAIN_DIR . '/main.vim')
endif
call pack#end()
if utils#is_vscode()
    if v:vim_did_enter
        execute 'source ' . fnameescape($LEOVIM_INIT_DIR . '/vscode.vim')
    else
        augroup leovim_vscode
            autocmd!
            autocmd VimEnter * ++once execute 'source ' . fnameescape($LEOVIM_INIT_DIR . '/vscode.vim')
        augroup END
    endif
endif
let g:leovim_loaded = 1
