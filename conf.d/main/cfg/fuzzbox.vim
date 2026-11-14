" Configure before Fuzzbox's plugin script registers its mappings.
" Sourced from conf.d/plug/application.vim, before PackAdd.
let g:fuzzbox_mappings = 0
let g:fuzzbox_dropdown = 1
let g:fuzzbox_keymaps = {
            \ 'menu_down': ["\<C-j>", "\<Down>"],
            \ 'menu_up': ["\<C-k>", "\<Up>"],
            \ }
" Extra open keys merged into fuzzbox's default actions:
" C-x (and C-s) open in split (plugin default), C-] additionally opens in vsplit.
let g:fuzzbox_actions = {"\<C-]>": function('fuzzbox#internal#actions#OpenFileVSplit')}
let g:fuzzbox_root_patterns = copy(g:root_patterns)
let g:fuzzbox_include_hidden = 0
let g:fuzzbox_exclude_dir = ['.git', '.hg', '.svn', '.vscode', '.idea', '.root', '.ccls']
let g:fuzzbox_exclude_file = ['*.swp', 'tags', '*.exe', '*.so', '*.dll', '*.pyd', '*.msi']
" Always ignore case. The grep builder hardcodes -S (smart case); rg/ugrep
" options are appended after it, so the later -i overrides it.
let g:fuzzbox_grep_ripgrep_options = ['-i']
let g:fuzzbox_grep_ugrep_options = ['-i']

command! -nargs=* FuzzyRootFiles call fuzzbox#Launch('files', {'actions': g:fuzzbox_actions, 'cwd': utils#get_root_dir(), 'prompt_text': <q-args>})
command! -nargs=* FuzzGitFiles call fuzzbox#Launch('files', {'actions': g:fuzzbox_actions, 'cwd': utils#get_vcs_dir(), 'command': 'git ls-files', 'prompt_text': <q-args>})
" Enumerate content once; the files selector fuzzily filters file:line:col:text.
let s:search_last = {'cwd': '', 'root': '', 'git': ''}
function! s:search(scope, ...) abort
    if a:0
        let s:search_last[a:scope] = a:1
    endif
    if a:scope ==# 'root'
        let dir = utils#get_root_dir()
    elseif a:scope ==# 'git'
        let dir = git#root_dir()
    else
        let dir = getcwd()
    endif
    if a:scope ==# 'git'
        let command = 'git grep -I -n --column -e "^"'
    elseif executable('rg')
        let command = 'rg --line-number --column --no-heading --color=never "^" .'
    else
        let command = 'grep -R -I -n -e "^" .'
    endif
    call fuzzbox#Launch('files', {
                \ 'actions': g:fuzzbox_actions,
                \ 'title': 'Content Search',
                \ 'command': command,
                \ 'cwd': dir,
                \ 'prompt_text': s:search_last[a:scope],
                \ })
endfunction

command! -nargs=* FuzzySearch call s:search('cwd', <q-args>)
command! -nargs=0 FuzzySearchLast call s:search('cwd')
command! -nargs=* FuzzySearchAll call s:search('root', <q-args>)
command! -nargs=0 FuzzySearchAllLast call s:search('root')
command! -nargs=* FuzzySearchGit call s:search('git', <q-args>)
command! -nargs=0 FuzzySearchGitLast call s:search('git')
