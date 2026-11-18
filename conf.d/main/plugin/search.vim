" Skip in VSCode environment
if utils#is_vscode()
    finish
endif
augroup leovim_search
    autocmd!
augroup END

if pack#installed_snacks()
    nnoremap <silent><nowait><M-l><M-l> <Cmd>lua Snacks.picker.lines()<Cr>
elseif pack#installed_leaderf()
    nnoremap <nowait><M-l><M-l> :Leaderf line --fuzzy --no-sort<Cr>
elseif pack#installed_fzf()
    nnoremap <nowait><M-l><M-l> :FzfBlines<Cr>
endif
if pack#installed_leaderf()
    nnoremap <silent><nowait><M-l><M-a> :Leaderf line --fuzzy --all --no-sort<Cr>
elseif pack#installed_fzf()
    nnoremap <silent><nowait><M-l><M-a> :FzfLines<Cr>
endif
" ------------------------
" y register for replace
" ------------------------
xnoremap / "yy/<C-r>=utils#escape(@y)<CR><Cr>
xnoremap ? "yy?<C-r>=utils#escape(@y)<CR><Cr>
xnoremap <Cr> "yy:%s/<C-r>=utils#escape(@y)<CR>/<C-r>=utils#escape(@y)<CR>/gc<Left><Left><Left>
" ----------------------------
" buffer search
" ----------------------------
function! s:search_cur(...)
    try
        if a:0 == 0
            let g:grep_word = utils#get_cword()
        else
            let g:grep_word = a:1
        endif
    catch /.*/
        call preview#errmsg("No search word offered")
        return
    endtry
    execute 'vimgrep /' . utils#escape(g:grep_word) . "/j %"
    if len(getqflist())
        execute "copen " . g:asyncrun_open
    endif
endfunction
command! -nargs=? GrepBuf call s:search_cur(<f-args>)
command! -nargs=0 GrepBufLast call s:search_cur(get(g:, 'grep_word', ''))
nnoremap z\ :GrepBuf <C-r>=utils#get_cword()<Cr><Cr>
xnoremap z\ :<C-u>GrepBuf <C-r>=utils#get_visual()<Cr><Cr>
nnoremap z. :GrepBufLast<CR>
nnoremap z/ :GrepBuf <C-r>=utils#get_cword()<Cr>
xnoremap z/ :<C-u>GrepBuf <C-r>=utils#get_visual()<Cr>
nnoremap z? :GrepBuf <C-r>=utils#escape(@")<Cr><Cr>
" ----------------------------
" using rg to search
" ----------------------------
if executable('rg')
    " NOTE: use --line-number --column instead of --vimgrep so that old rg versions work too
    set grepprg=rg\ --line-number\ --column\ --no-heading\ --smart-case\ --color=never
endif
function! s:grep(...)
    if a:0 == 0
        return
    endif
    let mode = a:000[-1]
    if mode == 1
        if a:0 == 1
            let g:grep_word = get(g:, 'grep_last', '')
        else
            let g:grep_word = a:1
            let g:grep_last = g:grep_word
        endif
    elseif mode == 2
        if a:0 == 1
            let g:grep_word = get(g:, 'grepall_last', '')
        else
            let g:grep_word = a:1
            let g:grepall_last = g:grep_word
        endif
    else
        return
    endif
    if executable('rg')
        if mode == 1
            let search_dir = '.'
        else
            let search_dir = utils#get_root_dir()
        endif
        let rg_cmd = &grepprg . ' ' . shellescape(g:grep_word) . ' ' . shellescape(search_dir)
        let lines = systemlist(rg_cmd)
        let qfl = []
        for l in lines
            if empty(l)
                continue
            endif
            " rg output: file:line:col:text, Windows: D:file:line:col:text
            " text itself may contain ':', so only match the prefix, take the rest as text
            if utils#is_win()
                let l = substitute(l, '\r', '', 'g')
            endif
            let m = matchlist(l, '^\v%([a-zA-Z]:)?(\f+):(\d+)(:(\d+))?:')
            if empty(m)
                continue
            endif
            let data = {'filename': m[1], 'lnum': m[2], 'col': m[4] != '' ? m[4] : 0, 'text': strpart(l, strlen(m[0]))}
            call add(qfl, data)
        endfor
        if !empty(qfl)
            call setqflist(qfl, 'r')
            execute "copen " . g:asyncrun_open
        endif
    else
        if mode == 1
            let cmd = printf('vimgrep /%s/j **/*', utils#escape(g:grep_word))
        else
            let cmd = printf('vimgrep /%s/j %s/**/*', utils#escape(g:grep_word), utils#get_root_dir())
        endif
        execute cmd
        if len(getqflist())
            execute "copen " . g:asyncrun_open
        endif
    endif
endfunction
command! GrepCurLast call s:grep(1)
command! -nargs=1 GrepCur call s:grep(<q-args>, 1)
command! GrepAllLast call s:grep(2)
command! -nargs=1 GrepAll call s:grep(<q-args>, 2)
" search
nnoremap s\ :GrepCur <C-r><C-w><Cr>
xnoremap s\ :<C-u>GrepCur <C-r>=utils#get_visual()<Cr><Cr>
nnoremap s[ :GrepCurLast<Cr>
nnoremap s] :GrepCur <C-r><C-w>
xnoremap s] :<C-u>GrepCur <C-r>=utils#get_visual()<Cr>
nnoremap s} :GrepCur <C-r>=@"<Cr><Cr>
" searchall
nnoremap s<Cr> :GrepAll <C-r><C-w><Cr>
xnoremap s<Cr> :<C-u>GrepAll <C-r>=utils#get_visual()<Cr><Cr>
nnoremap s. :GrepAllLast<Cr>
nnoremap s/ :GrepAll <C-r><C-w>
xnoremap s/ :<C-u>GrepAll <C-r>=utils#get_visual()<Cr>
nnoremap s? :GrepAll <C-r>=@"<Cr><Cr>
" --------------------------
" replace in filetype qf
" --------------------------
augroup leovim_search
    au Filetype qf nnoremap <buffer>r :cdo! s/<C-r>=get(g:, 'grep_word', '')<Cr>//ge<Left><Left><Left>
    au Filetype qf nnoremap <buffer>R :cdo! s/<C-r>=get(g:, 'grep_word', '')<Cr>//gc<Left><Left><Left>
    au Filetype qf nnoremap <buffer>W :cfdo! up
augroup END
" --------------------------
" <leader>: search from get_root (utils#get_root_dir), \: from git root, <Tab>: from cwd
" --------------------------
let s:search_tool = []
if pack#installed_leaderf() && executable('rg')
    call add(s:search_tool, 'leaderf')
    let g:Lf_DefaultExternalTool = "rg"
    " LeaderfLast
    nnoremap <nowait><C-f>. :Leaderf rg --recal<Cr>
    " next/previous
    nnoremap <nowait><C-f>; :Leaderf rg --next<Cr>
    nnoremap <nowait><C-f>, :Leaderf rg --previous<Cr>
    " C-f map in bottom
    nnoremap <nowait><C-f>e :Leaderf rg --bottom --no-ignore -L -S -e --cword
    xnoremap <nowait><C-f>e :<C-u>Leaderf rg --bottom --no-ignore -L -S -e "<C-r>=utils#get_visual()<Cr>"
    nnoremap <nowait><C-f>b :Leaderf rg --bottom --no-ignore -L -S --all-buffers --cword
    xnoremap <nowait><C-f>b :<C-u>Leaderf rg --bottom --no-ignore -L -S --all-buffers "<C-r>=utils#get_visual()<Cr>"
    nnoremap <nowait><C-f>w :Leaderf rg --bottom --no-ignore -L -S -w --cword
    xnoremap <nowait><C-f>w :<C-u>Leaderf rg --bottom --no-ignore -L -S -w "<C-r>=utils#get_visual()<Cr>"
    nnoremap <nowait><C-f>f :Leaderf rg --bottom --no-ignore -L -S -F --cword
    xnoremap <nowait><C-f>f :<C-u>Leaderf rg --bottom --no-ignore -L -S -F "<C-r>=utils#get_visual()<Cr>"
    nnoremap <nowait><C-f>x :Leaderf rg --bottom --no-ignore -L -S -x --cword
    xnoremap <nowait><C-f>x :<C-u>Leaderf rg --bottom --no-ignore -L -S -x "<C-r>=utils#get_visual()<Cr>"
    nnoremap <nowait><C-f>a :Leaderf rg --bottom --no-ignore --append --cword
    xnoremap <nowait><C-f>a :<C-u>Leaderf rg --bottom --no-ignore --append "<C-r>=utils#get_visual()<Cr>"
    nnoremap <nowait><C-f>i :LeaderfRgInteractive<Cr>
    " Keep source/config dotfiles searchable, but skip dependency caches and generated output.
    let g:Lf_RgConfig = [
                \ "--max-columns=10000",
                \ "--glob=!{.git,.svn,.hg,.bzr,.project,.vscode,.idea,.vim}",
                \ "--glob=!{.npm,.yarn,.pnpm-store,.cache,.aider*,.hermes,.omp,.pi}",
                \ "--glob=!{node_modules,__pycache__,.pytest_cache,.mypy_cache,.ruff_cache}",
                \ "--glob=!{.venv,venv,miniconda3,anaconda3}",
                \ "--glob=!{.tox,.nox,.eggs,*.egg-info,.gradle,.m2}",
                \ "--glob=!{build,dist,target,coverage,.coverage,htmlcov,.nyc_output}",
                \ "--glob=!{.next,.nuxt,.output,.svelte-kit,.turbo,.parcel-cache}",
                \ "--glob=!{*.pyc,*.pyo,*.o,*.obj,*.class,*.dll,*.so,*.dylib,*.exe}",
                \ "--glob=!{*.zip,*.tar,*.tar.gz,*.tgz,*.7z,*.rar,*.sqlite,*.sqlite3,*.db}",
                \ "--glob=!{*.log,*.swp,*.swo,*~,.DS_Store,Thumbs.db}",
                \ "--hidden"
                \ ]
    let g:Lf_RgStorePattern = "e"
    nnoremap <C-f><Tab> :Leaderf rg --no-ignore<Space>
    function! s:todo_note(string, ...)
        let string = a:string[1:-2]
        let lst = split(string, "\|")
        call map(lst, 'v:val . ":"')
        call map(lst, '"\"" . v:val . "\""')
        let cmd = "Leaderf rg -e " . join(lst, " -e ")
        " NOTE:  --wd-mode=F means 'local only'
        if a:0 && a:1
            let cmd .= ' --wd-mode=F'
        endif
        execute cmd
    endfunction
    command! LeaderfTODO call s:todo_note(g:todo_patterns, 0)
    command! LeaderfNOTE call s:todo_note(g:note_patterns, 0)
    command! LeaderfTodo call s:todo_note(g:todo_patterns, 1)
    command! LeaderfNote call s:todo_note(g:note_patterns, 1)
    nnoremap <nowait><C-f>t :LeaderfTODO<Cr>
    nnoremap <nowait><C-f>n :LeaderfNOTE<Cr>
    nnoremap <nowait><C-f>T :LeaderfTodo<Cr>
    nnoremap <nowait><C-f>N :LeaderfNote<Cr>
    " leaderf_search
    function! s:leaderf_search(...) abort
        let cmd = 'Leaderf rg --no-ignore --bottom -L -S '
        " NOTE: a:1 == 'local only'
        if a:0 >= 2 && a:000[-1] == 1
            let cmd = cmd . ' --wd-mode=f'
            let cmd = cmd . ' ' . join(a:000[:-2])
        elseif a:0
            let cmd = cmd . ' ' . join(a:000)
        endif
        exec cmd
    endfunction
    command! -nargs=* -complete=dir LeaderfSearch call s:leaderf_search(<f-args>, 1)
    command! -nargs=* LeaderfSearchAll call s:leaderf_search(<f-args>)
    " LeaderfSearch
    nnoremap <nowait><C-f>\ :LeaderfSearchAll <C-r><C-w><Cr>
    xnoremap <nowait><C-f>\ :<C-u>LeaderfSearchAll <C-r>=utils#get_visual()<Cr><Cr>
    nnoremap <nowait><C-f><C-f> :LeaderfSearchAll <C-r><C-w>
    xnoremap <nowait><C-f><C-f> :<C-u>LeaderfSearchAll <C-r>=utils#get_visual()<Cr>
    " LeaderfSearchAll
    nnoremap <nowait><C-f><Cr> :LeaderfSearchAll <C-r><C-w><Cr>
    xnoremap <nowait><C-f><Cr> :<C-u>LeaderfSearchAll <C-r>=utils#get_visual()<Cr><Cr>
    nnoremap <nowait><C-f>/ :LeaderfSearchAll <C-r><C-w>
    xnoremap <nowait><C-f>/ :<C-u>LeaderfSearchAll <C-r>=utils#get_visual()<Cr>
    " search register
    nnoremap <nowait><C-f>? :Leaderf rg --no-ignore --auto-preview -L -S <C-r>=@"<Cr>
    " flygrep
    nnoremap <nowait><C-f>] :Leaderf rg --no-ignore --auto-preview -L -S --cword<Cr>
    xnoremap <nowait><C-f>] :<C-u>Leaderf rg --no-ignore --auto-preview -L -S "<C-r>=utils#get_visual()<Cr>"<Cr>
    nnoremap <nowait><C-f><C-]> :Leaderf rg --no-ignore --auto-preview -L -S --wd-mode=f --cword<Cr>
    xnoremap <nowait><C-f><C-]> :<C-u>Leaderf rg --no-ignore --auto-preview -L -S --wd-mode=f "<C-r>=utils#get_visual()<Cr>"<Cr>
endif
if pack#installed_fzf()
    call add(s:search_tool, 'fzf')
    nnoremap <nowait><leader>/ :FzfSearchAll<Cr>
    nnoremap <nowait><leader>. :FzfSearchAllLast<Cr>
    nnoremap <nowait><leader>\ :FzfSearchAll <C-r><C-w>
    xnoremap <nowait><leader>\ :<C-u>FzfSearchAll <C-r>=utils#get_visual()<Cr>
    nnoremap <nowait><leader>? :FzfSearchAll <C-r>=@"<Cr><Cr>
    nnoremap <nowait><leader>f/ :FzfSearchAll <C-r>=utils#file_name_no_ext()<Cr><Cr>
    nnoremap <nowait><leader>f\ :FzfSearchAll <C-r>=utils#basename(utils#abs_dir())<Cr><Cr>
    nnoremap <nowait><Tab>/ :FzfSearch<Cr>
    nnoremap <nowait><Tab>. :FzfSearchLast<Cr>
    nnoremap <nowait><Tab>\ :FzfSearch <C-r><C-w>
    xnoremap <nowait><Tab>\ :<C-u>FzfSearch <C-r>=utils#get_visual()<Cr>
    nnoremap <nowait><Tab>? :FzfSearch <C-r>=@"<Cr><Cr>
    nnoremap <nowait><Tab>f/ :FzfSearch <C-r>=utils#file_name_no_ext()<Cr><Cr>
    nnoremap <nowait><Tab>f\ :FzfSearch <C-r>=utils#basename(utils#abs_dir())<Cr><Cr>
    nnoremap <nowait>\/ :FzfSearchGit<Cr>
    nnoremap <nowait>\. :FzfSearchGitLast<Cr>
    nnoremap <nowait>\\ :FzfSearchGit <C-r><C-w>
    xnoremap <nowait>\\ :<C-u>FzfSearchGit <C-r>=utils#get_visual()<Cr>
    nnoremap <nowait>\? :FzfSearchGit <C-r>=@"<Cr><Cr>
    nnoremap <nowait>\f/ :FzfSearchGit <C-r>=utils#file_name_no_ext()<Cr><Cr>
    nnoremap <nowait>\f\ :FzfSearchGit <C-r>=utils#basename(utils#abs_dir())<Cr><Cr>
endif
call add(s:search_tool, 'grep')
let g:search_tool = join(s:search_tool, '-')
