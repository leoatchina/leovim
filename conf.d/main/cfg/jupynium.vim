" set url
let g:jupynium_ip = get(g:, 'jupynium_ip', 'localhost')
let g:jupynium_port = get(g:, 'jupynium_port', 9999)
let g:jupynium_protocal = get(g:, 'jupynium_protocal', 'http')
let g:jupynium_url = get(g:, 'jupynium_url', printf("%s://%s:%d/nbclassic", g:jupynium_protocal, g:jupynium_ip, g:jupynium_port))
" self defined function
function! s:jupynium_run(...)
    let jupynium_urls = get(g:, 'jupynium_urls', [g:jupynium_url])
    if len(jupynium_urls) == 1
        let t:jupynium_url = jupynium_urls[0]
    else
        let t:jupynium_url = utils#choose_one(jupynium_urls, 'Choose a jupynium url', 1)
    endif
    if empty(t:jupynium_url)
        return
    endif
    try
        if a:0 && a:1 > 0
            execute "JupyniumStartAndAttachToServerInTerminal ". t:jupynium_url
        else
            execute "JupyniumStartAndAttachToServer ". t:jupynium_url
        endif
    catch /.*/
        call preview#errmsg("JupyniumStartAndAttachToServer Error")
    endtry
endfunction
command! JupyniumRun call s:jupynium_run()
command! JupyniumRunInTerminal call s:jupynium_run(1)
function! s:execute_and_forward() abort
    JupyniumExecuteSelectedCells
    let endline = search('^# %%', 'nW')
    if endline == 0
        let endline = line("$")
    elseif endline != line("$")
        let endline += 1
    endif
    execute "normal! " . endline . 'G'
endfunction
command JupyniumExecuteSelectedCellsForward call s:execute_and_forward()
" commands
command! JupyniumCommands call FzfCallCommands('JupyniumCommands', 'Jupynium', ['JupyniumRun'])
