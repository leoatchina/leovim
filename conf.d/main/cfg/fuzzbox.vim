" Configure before Fuzzbox's plugin script registers its mappings.
" Sourced from conf.d/plug/application.vim, before PackAdd.
let g:fuzzbox_mappings = 0
let g:fuzzbox_dropdown = 1
let g:fuzzbox_keymaps = {
            \ 'menu_down': ["\<C-j>", "\<Down>"],
            \ 'menu_up': ["\<C-k>", "\<Up>"],
            \ 'preview_shift_up': ["\<C-b>"],
            \ 'preview_shift_down': ["\<C-f>"],
            \ }
" C-f / C-b scroll the preview a few lines, like fzf and LeaderF. fuzzbox has
" no single-line preview scroll: 'preview_shift_*' is the finest step (3 lines),
" 'preview_page_*' would move a whole page and 'preview_scroll_*' half a page
" (those stay on <S-Up> / <S-Down>). The preview popup has a higher zindex than
" the prompt, so its filter consumes C-b / C-f before the prompt cursor keys;
" the prompt keeps <Home> for cursor-begin, and C-f was not a prompt key.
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
