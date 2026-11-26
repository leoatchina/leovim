" ----------------------------------------
" Vim owns declarations, installation/script state, runtimepath and Vim config.
" ----------------------------------------
" Called by conf.d/init.vim; this is an enhancement layer, not another entrypoint.
" Registration copies deps into ordered lists. Missing dependencies stay retryable.
" pack#loaded() describes scripts, not completion of a Neovim init/Lua group.
" pack#end(): prepare triggers/plan -> preload Vim config -> plug#end -> finish Lua.
" Failed command requests restore their proxy only if no real command was defined.

function! pack#get(pack) abort
    return index(g:packs, a:pack) >= 0
endfunction

function! pack#add(...) abort
    if a:0 == 0
        return
    endif
    for require in a:000
        if index(g:packs, require) < 0
            call add(g:packs, require)
        endif
    endfor
endfunction

function! pack#planned(...) abort
    if a:0 <= 1
        return a:0 == 1 && has_key(g:plugs, a:1)
    endif
    return empty(filter(copy(a:000), '!has_key(g:plugs, v:val)'))
endfunction

function! pack#installed(...) abort
    if a:0 <= 1
        return a:0 == 1 && has_key(g:plugs, a:1) && isdirectory(get(g:plugs[a:1], 'dir', ''))
    endif
    return empty(filter(copy(a:000),
                \ '!has_key(g:plugs, v:val) || !isdirectory(get(g:plugs[v:val], "dir", ""))'))
endfunction

" Cached scheduler queries; pack#installed() remains a live directory check.
let s:installed_cache = {}

" Positive-only cache: missing plugins stay retryable after a later install.
function! pack#installed_cached(name) abort
    if !get(s:installed_cache, a:name, 0) && pack#installed(a:name)
        let s:installed_cache[a:name] = 1
    endif
    return get(s:installed_cache, a:name, 0)
endfunction

" Feature combinations.
function! pack#planned_fzf() abort
    return pack#planned('fzf', 'fzf.vim')
endfunction

function! pack#planned_leaderf() abort
    return pack#planned('LeaderF')
endfunction

function! pack#planned_coc() abort
    return pack#get('coc') && g:node_version >= 24 && has('patch-9.0.0438')
endfunction

function! pack#planned_cmp() abort
    return pack#get('cmp') && has('nvim')
endfunction

function! pack#planned_blink() abort
    return pack#get('blink') && has('nvim')
endfunction

function! pack#planned_lsp() abort
    return (pack#get('cmp') || pack#get('blink')) && has('nvim')
endfunction

function! pack#planned_adv_comp_eng() abort
    return pack#planned_coc() || pack#planned_lsp()
endfunction

function! pack#planned_treesitter() abort
    return pack#planned('nvim-treesitter')
endfunction

function! pack#planned_dap() abort
    return pack#planned('nvim-dap')
endfunction

function! pack#planned_mason() abort
    return pack#planned('mason.nvim')
endfunction

function! pack#pref_fzf() abort
    return pack#planned_fzf() && (get(g:, 'prefer_fzf', utils#is_unix()) || !pack#planned_leaderf())
endfunction

function! pack#installed_fzf() abort
    return pack#installed('fzf', 'fzf.vim')
endfunction

function! pack#installed_leaderf() abort
    return pack#installed('LeaderF')
endfunction

function! pack#installed_snacks() abort
    return has('nvim') && pack#installed('snacks.nvim')
endfunction

function! pack#installed_fuzzbox() abort
    return v:version >= 900 && has('vim9script') && has('popupwin')
                \ && pack#installed('fuzzbox.vim')
endfunction

function! pack#installed_lsp() abort
    return pack#installed(
                \ 'nvim-lspconfig',
                \ 'mason-lspconfig.nvim',
                \ 'call-graph.nvim',
                \ 'aerial.nvim',
                \ 'conform.nvim',
                \ )
endfunction

function! pack#installed_coc() abort
    return pack#installed('coc.nvim', 'coc-fzf', 'friendly-snippets') && pack#planned_fzf()
endfunction

function! pack#installed_blink() abort
    return pack#installed('blink.cmp', 'blink.lib', 'blink-cmp-deps', 'friendly-snippets', 'nvim-autopairs')
endfunction

function! pack#installed_cmp() abort
    return pack#installed(
                \ 'nvim-cmp',
                \ 'cmp-nvim-lsp',
                \ 'cmp-nvim-lua',
                \ 'cmp-buffer',
                \ 'cmp-cmdline',
                \ 'cmp-vsnip',
                \ 'cmp-async-path',
                \ 'lspkind-nvim',
                \ 'colorful-menu.nvim',
                \ 'friendly-snippets',
                \ 'nvim-autopairs',
                \ )
endfunction

function! pack#installed_treesitter() abort
    return pack#installed(
                \ 'nvim-treesitter',
                \ 'hlargs.nvim',
                \ 'nvim-treesitter-textobjects',
                \ 'nvim-treesitter-context',
                \ )
endfunction

function! pack#installed_dap() abort
    return pack#installed(
                \ 'nvim-dap',
                \ 'nvim-dap-ui',
                \ 'nvim-nio',
                \ 'mason.nvim',
                \ 'mason-nvim-dap.nvim',
                \ )
endfunction

function! pack#installed_mason() abort
    return pack#installed('mason.nvim')
endfunction

function! pack#installed_adv() abort
    return pack#installed('coc.nvim') || pack#installed_lsp()
endfunction

function! pack#lazy(name) abort
    if get(get(g:, 'pack_lazy', {}), a:name, 0)
        return 1
    endif
    if !has_key(g:plugs, a:name)
        return 0
    endif
    let spec = g:plugs[a:name]
    return has_key(spec, 'on') || has_key(spec, 'for')
endfunction

function! pack#loaded(name) abort
    if get(get(g:, 'pack_loaded', {}), a:name, 0)
        return 1
    endif
    " Non-lazy plugins that were missing at pack#end() never got sourced;
    " they stay retryable through plug#load instead of being pre-marked.
    if !pack#lazy(a:name) && !get(get(g:, 'pack_pending', {}), a:name, 0)
                \ && pack#installed_cached(a:name)
        let g:pack_loaded[a:name] = 1
        return 1
    endif
    return 0
endfunction

" Private declaration and trigger registries.
let s:on_patterns = []
let s:cmd_proxies = {}
let s:map_plugins = {}
let s:opt_plugs = {}
let s:vim_groups = {}
let s:vim_sourced = {}
let s:vim_loading = {}

function! pack#declare(plugin, ...) abort
    let plugin = substitute(a:plugin, '[\/]\+$', '', 'g')
    let opts = a:0 > 0 ? copy(a:1) : {}
    if has_key(opts, 'as') && !empty(opts.as)
        let key_name = opts.as
    elseif plugin =~ '/'
        let key_name = split(plugin, '/')[-1]
    else
        let key_name = plugin
    endif
    let extras = {}
    for field in ['deps', 'init', 'lua', 'vim']
        if has_key(opts, field)
            let extras[field] = remove(opts, field)
        endif
    endfor
    let nvim_extras = filter(copy(extras), 'v:key !=# "vim" && v:key !=# "deps"')
    if !has('nvim') && !empty(nvim_extras)
        echoerr 'PackAdd init/lua are Neovim-only: ' . key_name
    endif
    if has_key(extras, 'vim') && (type(extras.vim) != type('') || empty(extras.vim))
        echoerr 'PackAdd: vim must be a non-empty string: ' . key_name
    endif
    call pack#register(key_name, extras)
    if has_key(g:plugs, key_name)
        return
    endif
    if has_key(opts, 'on') || has_key(opts, 'for')
        let g:pack_lazy[key_name] = 1
    endif
    if has_key(opts, 'on')
        let opts.on = pack#register_on(key_name, opts.on)
    endif

    if plugin =~ '/'
        call plug#(plugin, opts)
    elseif has_key(s:opt_plugs, plugin)
        call plug#(s:opt_plugs[plugin], opts)
    else
        echoe plugin . ' not exists'
    endif
endfunction

function! pack#register(name, extras) abort
    let extras = copy(a:extras)
    if has_key(extras, 'deps')
        if type(extras.deps) == type('')
            let extras.deps = [extras.deps]
        elseif type(extras.deps) == type([])
            let extras.deps = copy(extras.deps)
        else
            throw 'PackAdd: deps must be a string or list of strings: ' . a:name
        endif
    endif
    if has_key(g:pack_specs, a:name)
        let existing = g:pack_specs[a:name]
        if has_key(extras, 'init')
            throw printf('PackAdd: duplicate init binding for %s', a:name)
        endif
        if has_key(extras, 'lua')
            throw printf('PackAdd: duplicate lua binding for %s', a:name)
        endif
        if has_key(extras, 'vim')
            if has_key(existing, 'vim') && existing.vim !=# extras.vim
                throw printf('PackAdd: duplicate vim binding for %s', a:name)
            endif
            let existing.vim = extras.vim
            call s:register_vim_group(a:name, extras.vim)
        endif
        if has_key(extras, 'deps')
            let cur_deps = get(existing, 'deps', [])
            for dep in extras.deps
                if index(cur_deps, dep) < 0
                    call add(cur_deps, dep)
                endif
            endfor
            let existing.deps = cur_deps
        endif
        return
    endif
    let spec = extras
    let spec.order = len(g:pack_order) + 1
    let g:pack_specs[a:name] = spec
    call add(g:pack_order, a:name)
    if has_key(extras, 'vim')
        call s:register_vim_group(a:name, extras.vim)
    endif
endfunction

" Vim configuration groups.
function! s:register_vim_group(plugin, group) abort
    if !has_key(s:vim_groups, a:group)
        let s:vim_groups[a:group] = []
    endif
    if index(s:vim_groups[a:group], a:plugin) < 0
        call add(s:vim_groups[a:group], a:plugin)
    endif
endfunction

function! s:source_vim_group(group) abort
    if get(s:vim_sourced, a:group, 0)
        return 1
    endif
    if get(s:vim_loading, a:group, 0)
        return 0
    endif
    let members = get(s:vim_groups, a:group, [])
    if empty(members)
        return 0
    endif

    " 1. 多个插件对一个vim时，对应的插件必须全部已安装
    for member in members
        if !pack#installed(member)
            return 0
        endif
    endfor

    let s:vim_loading[a:group] = 1
    try
        " 2. 计划好deps后 (所有依赖必须已安装，未加载的依赖先加载)
        for member in members
            let spec = get(g:pack_specs, member, {})
            for dep in get(spec, 'deps', [])
                if empty(dep) | continue | endif
                if !pack#installed(dep)
                    return 0
                endif
                if !pack#loaded(dep) && !pack#load_raw(dep)
                    return 0
                endif
            endfor
        endfor

        " 3. 才source，当然只source一次
        let file = expand('$LEOVIM_CFG_DIR/' . a:group . '.vim')
        if filereadable(file)
            let s:vim_sourced[a:group] = 1
            execute 'source ' . fnameescape(file)
            return 1
        endif
    finally
        unlet s:vim_loading[a:group]
    endtry
    return 0
endfunction

function! s:prepare_vim_cfg(plugin) abort
    let spec = get(g:pack_specs, a:plugin, {})
    if has_key(spec, 'vim')
        call s:source_vim_group(spec.vim)
    endif
endfunction

function! pack#source_vim(group) abort
    return s:source_vim_group(a:group)
endfunction

function! pack#vim_sourced(group) abort
    return get(s:vim_sourced, a:group, 0)
endfunction

" Script loading; pack#loaded() does not imply Lua configuration is complete.
" Guarantee a loaded plugin's dir stays on runtimepath. vim-plug can skip
" its own rtp insert when its internal loaded-mark disagrees with ours
" (e.g. a startup plugin briefly seen missing on slow/network mounts).
function! s:ensure_rtp(names) abort
    let rtp_dirs = map(split(&rtp, ','), 'substitute(v:val, "[/\\\\]*$", "", "")')
    for name in a:names
        let dir = substitute(get(get(g:plugs, name, {}), 'dir', ''), "[/\\\\]*$", "", '')
        if dir !=# '' && isdirectory(dir) && index(rtp_dirs, dir) < 0
            execute 'set rtp^=' . escape(dir, ' ,\')
            call add(rtp_dirs, dir)
        endif
    endfor
endfunction


function! pack#load_raw(plugins) abort
    let plugins = type(a:plugins) == type([]) ? a:plugins : [a:plugins]
    let unloaded = filter(copy(plugins), '!pack#loaded(v:val)')
    if empty(unloaded)
        return 1
    endif
    let missing = filter(copy(unloaded), '!pack#installed_cached(v:val)')
    if !empty(missing)
        return 0
    endif
    for plugin in unloaded
        let spec = get(g:pack_specs, plugin, {})
        for dep in get(spec, 'deps', [])
            if !empty(dep) && (!pack#installed_cached(dep)
                        \ || (!pack#loaded(dep) && !pack#load_raw(dep)))
                return 0
            endif
        endfor
        call s:prepare_vim_cfg(plugin)
    endfor
    call call('plug#load', unloaded)
    call s:ensure_rtp(unloaded)
    for plugin in unloaded
        if has_key(g:pack_pending, plugin)
            call remove(g:pack_pending, plugin)
        endif
        let g:pack_loaded[plugin] = 1
    endfor
    return 1
endfunction

function! pack#load(plugins) abort
    if has('nvim')
        return luaeval("require('pack').load_request(_A)", a:plugins)
    endif
    return pack#load_raw(a:plugins)
endfunction

" Command and mapping triggers.
function! s:is_on_regex(value, is_map) abort
    if a:is_map
        return a:value =~# '[.*\[~^$\\]'
    endif
    return a:value !~# '^[A-Z][A-Za-z0-9]*!\?$'
endfunction

function! s:validate_on_regex(pattern, plugin) abort
    try
        call match('', a:pattern)
    catch /^Vim\%((\a\+)\)\=:E/
        throw printf('PackAdd: invalid on regex for %s: %s', a:plugin, a:pattern)
    endtry
endfunction

function! pack#register_on(plugin, value) abort
    let values = type(a:value) == type([]) ? copy(a:value) : [a:value]
    let plug_exact = []
    for value in values
        if type(value) != type('') || empty(value)
            throw printf('PackAdd: on for %s must be a string or string list', a:plugin)
        endif
        let is_map = stridx(value, '<Plug>') == 0
        let is_regex = s:is_on_regex(value, is_map)
        if is_regex
            call s:validate_on_regex(value, a:plugin)
        endif
        if is_map
            let s:map_plugins[a:plugin] = 1
        endif
        if is_regex
            call add(s:on_patterns, {
                        \ 'plugin': a:plugin,
                        \ 'pattern': value,
                        \ 'map': is_map,
                        \ })
        elseif is_map
            call add(plug_exact, value)
        else
            let cmd_name = substitute(value, '!$', '', '')
            if !has_key(s:cmd_proxies, cmd_name)
                let s:cmd_proxies[cmd_name] = []
            endif
            if index(s:cmd_proxies[cmd_name], a:plugin) < 0
                call add(s:cmd_proxies[cmd_name], a:plugin)
            endif
        endif
    endfor
    return plug_exact
endfunction

function! s:define_cmd_proxy(cmd, names) abort
    let mods_expr = has('patch-7.4.1898') ? '<q-mods>' : '""'
    execute printf(
                \ 'command! -nargs=* -range -bang -complete=file %s call pack#lod_cmd(%s, "<bang>", <line1>, <line2>, <q-args>, %s, %s)',
                \ a:cmd, string(a:cmd), mods_expr, string(a:names))
endfunction

function! pack#lod_cmd(cmd, bang, l1, l2, args, mods, names) abort
    execute 'silent! delc ' . a:cmd
    let loaded = 0
    try
        let loaded = pack#load(a:names)
    finally
        if !loaded && exists(':' . a:cmd) != 2
            call s:define_cmd_proxy(a:cmd, a:names)
        endif
    endtry
    if !loaded
        return
    endif
    let range = (a:l1 == a:l2 ? '' : (a:l1 . ',' . a:l2))
    execute printf('%s %s%s%s %s', a:mods, range, a:cmd, a:bang, a:args)
endfunction



function! s:add_on_value(plugin, value) abort
    let current = get(g:plugs[a:plugin], 'on', [])
    let current = type(current) == type([]) ? current : [current]
    if index(current, a:value) < 0
        call add(current, a:value)
    endif
    let g:plugs[a:plugin].on = current
endfunction

function! s:collect_plug_targets() abort
    let targets = []
    let seen = {}
    if exists('*maplist')
        for mapping in maplist()
            let target = get(mapping, 'rhs', '')
            if stridx(target, '<Plug>') == 0 && !has_key(seen, target)
                let seen[target] = 1
                call add(targets, target)
            endif
        endfor
        return targets
    endif
    " Fallback for Vim 7.4.1578 - 9.0.0683 without maplist(): parse global :map / :map! output.
    for cmd in ['map', 'map!']
        for line in split(utils#execute(cmd), '\r\?\n')
            let target = matchstr(line, '\C^.\{3}\S\+\s\+[*&@]*\s*\zs<Plug>.*$')
            if !empty(target) && !has_key(seen, target)
                let seen[target] = 1
                call add(targets, target)
            endif
        endfor
    endfor
    return targets
endfunction

function! s:prepare_on() abort
    let map_items = filter(copy(s:on_patterns), 'v:val.map && has_key(g:plugs, v:val.plugin)')
    if !empty(map_items)
        let targets = s:collect_plug_targets()
        for item in map_items
            for target in targets
                if target =~# item.pattern
                    call s:add_on_value(item.plugin, target)
                endif
            endfor
        endfor
    endif
    augroup leovim_pack_hooks
        autocmd!
        autocmd CmdUndefined * call pack#on_cmd(expand('<amatch>'))
    augroup END
endfunction

" Capture the editing context before loading scripts can change it.
function! pack#lod_map(target, names, with_prefix, visual) abort
    let prefix = ''
    if a:with_prefix
        let prefix = (v:count ? v:count : '') . '"' . v:register . a:visual
        if mode(1) ==# 'no'
            let prefix = (v:operator ==# 'c' ? "\<Esc>" : '') . prefix . v:operator
        endif
    endif
    if !pack#load(a:names)
        return
    endif
    " Insert replay before pending input; do not drain getchar() or lose typeahead.
    let target = substitute(a:target, '^<Plug>', "\<Plug>", '')
    call feedkeys(prefix . target, 'mi')
endfunction

function! s:prepare_maps() abort
    let targets = {}
    for name in g:pack_order
        if !has_key(s:map_plugins, name)
            continue
        endif
        for target in get(g:plugs[name], 'on', [])
            if stridx(target, '<Plug>') == 0
                if !has_key(targets, target)
                    let targets[target] = []
                endif
                if index(targets[target], name) < 0
                    call add(targets[target], name)
                endif
            endif
        endfor
    endfor
    for [target, names] in items(targets)
        for [mode, enter, visual] in [
                    \ ['i', '<C-\><C-O>', ''], ['n', '', ''],
                    \ ['v', '', 'gv'], ['o', '', '']]
            " Only replace vim-plug's proxy, never a real/user mapping.
            if maparg(target, mode) =~# '\Ccall <SNR>\d\+_lod_map('
                execute printf(
                            \ '%snoremap <silent> %s %s:<C-U>call pack#lod_map(%s, %s, %d, %s)<CR>',
                            \ mode, target, enter, string(target), string(names),
                            \ mode !=# 'i', string(visual))
            endif
        endfor
    endfor
endfunction

function! pack#on_cmd(command) abort
    let plugins = []
    for item in s:on_patterns
        if !item.map && a:command =~# item.pattern
                    \ && index(plugins, item.plugin) < 0
            call add(plugins, item.plugin)
        endif
    endfor
    if !empty(plugins)
        call pack#load(plugins)
    endif
endfunction

" Lifecycle and update.
function! pack#begin(plugin_home) abort
    let g:pack_specs = {}
    let g:pack_order = []
    let g:pack_lazy = {}
    let g:pack_loaded = {}
    let g:pack_pending = {}
    let s:on_patterns = []
    let s:cmd_proxies = {}
    let s:map_plugins = {}
    let s:opt_plugs = {}
    let s:vim_groups = {}
    let s:vim_sourced = {}
    let s:vim_loading = {}

    let s:installed_cache = {}
    for opt_dir in [$LEOVIM_OPT_DIR, $LEOVIM_FORK_OPT_DIR, $LEOVIM_CLONE_OPT_DIR]
        for plug_dir in globpath(opt_dir, '*', 0, 1)
            if isdirectory(plug_dir)
                let abs_dir = substitute(fnamemodify(plug_dir, ':p'), '[\\/]$', '', '')
                let s:opt_plugs[fnamemodify(abs_dir, ':t')] = abs_dir
            endif
        endfor
    endfor
    let g:plugs = {}
    let g:plug_threads = get(g:, 'plug_threads', 16)
    augroup leovim_pack_hooks
        autocmd!
    augroup END
    augroup leovim_pack_vim_for
        autocmd!
    augroup END
    execute 'set rtp^=' . escape($LEOVIM_MAIN_DIR, ' ,\')
    execute 'set rtp+=' . escape($LEOVIM_MAIN_DIR . '/after', ' ,\')
    if has('nvim')
        lua require('pack').reset()
    endif
    call plug#begin(a:plugin_home)
    command! -nargs=+ PackAdd call pack#declare(<args>)
    command! PackUpdate call pack#update()
    nnoremap <silent><Tab>u :PackUpdate<Cr>
    nnoremap <silent><Tab>i :PlugInstall<Cr>
    command! PackCommands call FzfCallCommands('PackCommands', 'Pack', 'Plug')
    nnoremap <silent><Tab>: :PackCommands<Cr>
endfunction

function! pack#end() abort
    call s:prepare_on()
    if has('nvim')
        lua require('pack').prepare()
    endif
    for name in g:pack_order
        if has_key(g:plugs, name) && !pack#lazy(name) && !pack#installed(name)
            let g:pack_pending[name] = 1
            " Keep vim-plug from pre-marking an absent startup plugin loaded.
            let g:plugs[name].on = []
        endif
    endfor
    let once_mod = (has('nvim') || has('patch-8.1.1113')) ? '++once ' : ''
    augroup leovim_pack_vim_for
        autocmd!
        for [name, spec] in items(g:pack_specs)
            if has_key(spec, 'vim') && has_key(g:plugs, name) && has_key(g:plugs[name], 'for')
                let for_fts = g:plugs[name].for
                let for_fts = type(for_fts) == type([]) ? for_fts : [for_fts]
                for ft in for_fts
                    execute printf('autocmd FileType %s %scall <SID>prepare_vim_cfg(%s)', ft, once_mod, string(name))
                endfor
            endif
        endfor
    augroup END
    for name in g:pack_order
        if !pack#lazy(name) && pack#installed(name)
            call s:prepare_vim_cfg(name)
        endif
    endfor
    call plug#end()
    " Startup plugins must be on rtp even when vim-plug's own bookkeeping
    " skipped them (seen-missing-at-end race on slow mounts).
    call s:ensure_rtp(filter(copy(g:pack_order),
                \ '!pack#lazy(v:val) && pack#installed(v:val)'))
    execute 'set rtp-=' . escape($LEOVIM_MAIN_DIR . '/after', ' ,\')
    execute 'set rtp+=' . escape($LEOVIM_MAIN_DIR . '/after', ' ,\')


    call s:prepare_maps()
    for [cmd, names] in items(s:cmd_proxies)
        if exists(':' . cmd) != 2
            call s:define_cmd_proxy(cmd, names)
        endif
    endfor
    if has('nvim')
        lua require('pack').finish()
    endif
endfunction

function! pack#update() abort
    " Re-read packs from scratch so deletions in ~/.vimrc.opt take effect;
    " CLI-injected packs survive via the snapshot taken in init.vim.
    let g:packs = copy(get(g:, 'leovim_cli_packs', []))
    let vimrc_opt = expand('~/.vimrc.opt')
    if filereadable(vimrc_opt)
        execute 'source ' . fnameescape(vimrc_opt)
    endif
    PlugUpdate
endfunction
