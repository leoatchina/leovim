" vim9debug: behaviour tests for the template engine and configuration files.
"
" Run with:
"   vim --clean -Nu NONE -Es \
"     -c 'set rtp+=/mnt/users/leo/projects/vim9debug/vim9debug' \
"     -c 'runtime plugin/vim9debug.vim' \
"     -S /mnt/users/leo/projects/vim9debug/vim9debug/tests/test_config_templates.vim \
"     -c 'qall!'
"
" Covered: ${var} / ${var:default} / $$ / *${list} expansion, computed
" variables, built-in template generation, .vim9debug.json and .vimspector.json
" parsing, Resolve() (parameters + overrides + adapter commands) and JSON
" encoding.

let s:root = fnamemodify(expand('<sfile>:p'), ':h:h')
if !exists('g:vim9debug_loaded')
  execute 'set runtimepath^=' . fnameescape(s:root)
  runtime plugin/vim9debug.vim
endif

let s:tmp = tempname()
call mkdir(s:tmp, 'p')
let g:vim9debug_gadget_root = s:tmp . '/gadgets'
unlet! g:vim9debug_custom_gadgets

function! s:Cleanup() abort
  silent! execute 'bwipeout! ' . bufnr('%')
  unlet! g:vim9debug_gadget_root
  unlet! g:vim9debug_custom_gadgets
  unlet! g:vim9debug_workspace_root
  silent! unlet $VIM9DEBUG_TEST_ENV
  call delete(s:tmp, 'rf')
endfunction

" ---------------------------------------------------------------------------
" 1. ${...} expansion basics
" ---------------------------------------------------------------------------
let s:ctx = {'workspaceRoot': '/work', 'args': ['--a', '--b'], 'flag': 1,
      \ 'truth': v:true}
call assert_equal('/work/src/main.py',
      \ vim9debug#templates#ExpandString('${workspaceRoot}/src/main.py', s:ctx))
call assert_equal('fallback',
      \ vim9debug#templates#ExpandString('${missing:fallback}', s:ctx))
call assert_equal('/work/x',
      \ vim9debug#templates#ExpandString('${missing:${workspaceRoot}/x}', s:ctx))
call assert_equal('$HOME',
      \ vim9debug#templates#ExpandString('$$HOME', s:ctx))
call assert_equal('1',
      \ vim9debug#templates#ExpandString('${flag}', s:ctx))
call assert_equal('true',
      \ vim9debug#templates#ExpandString('${truth}', s:ctx))
call assert_equal('a$b',
      \ vim9debug#templates#ExpandString('a$$b', s:ctx))

" Unknown variables stay verbatim and are reported.
call assert_equal('${nope}',
      \ vim9debug#templates#ExpandString('${nope}', s:ctx))
call assert_equal(['nope'], vim9debug#templates#LastUnresolved())

" The unresolved list is reset by the next expansion.
call assert_equal('ok', vim9debug#templates#ExpandString('ok', s:ctx))
call assert_equal([], vim9debug#templates#LastUnresolved())

" An empty default is a real default.
call assert_equal('',
      \ vim9debug#templates#ExpandString('${nope:}', s:ctx))

" Strict expansion turns unresolved names into an error.
let s:thrown = ''
try
  call vim9debug#templates#ExpandStrict('${nope}', s:ctx)
catch
  let s:thrown = v:exception
endtry
call assert_match('unresolved variable', s:thrown)

" ---------------------------------------------------------------------------
" 2. list splice and recursive containers
" ---------------------------------------------------------------------------
let s:spliced = vim9debug#templates#Expand(
      \ {'args': ['*${args}', 'tail']}, s:ctx)
call assert_equal(['--a', '--b', 'tail'], s:spliced.args)

let s:plain = vim9debug#templates#Expand({'args': ['${args}']}, s:ctx)
call assert_equal(['--a --b'], s:plain.args)

let s:unknown_splat = vim9debug#templates#Expand({'args': ['*${nope}']}, s:ctx)
call assert_equal(['*${nope}'], s:unknown_splat.args)
call assert_equal(['nope'], vim9debug#templates#LastUnresolved())

let s:nested = vim9debug#templates#Expand(
      \ {'a': {'b': '${workspaceRoot}'}, 'c': [{'d': '${flag}'}]}, s:ctx)
call assert_equal('/work', s:nested.a.b)
call assert_equal('1', s:nested.c[0].d)

" A scalar spliced by *${...} is split with shell-like quoting rules.
let s:scalar_splat = vim9debug#templates#Expand({'args': ['*${flag}']}, s:ctx)
call assert_equal(['1'], s:scalar_splat.args)

call assert_equal(['-x', 'y z'],
      \ vim9debug#templates#SplitArgs('-x "y z"'))
call assert_equal(['-x', 'y z'],
      \ vim9debug#templates#SplitArgs('-x ''y z'''))
call assert_equal(['one', 'two three', ''],
      \ vim9debug#templates#SplitArgs('one "two three" ""'))

let s:quoted_ctx = {'workspaceRoot': '/work', 'splitargs': '-x "y z"'}
let s:string_splat = vim9debug#templates#Expand(
      \ {'args': ['*${splitargs}']}, s:quoted_ctx)
call assert_equal(['-x', 'y z'], s:string_splat.args)

" ---------------------------------------------------------------------------
" 3. computed variables from the current buffer
" ---------------------------------------------------------------------------
let s:src = s:tmp . '/hello.py'
call writefile(['print(1)'], s:src)
execute 'edit ' . fnameescape(s:src)

let s:computed = vim9debug#templates#Context({'workspaceRoot': s:tmp})
call assert_equal(s:src, s:computed.file)
call assert_equal(s:src, s:computed.absoluteFile)
call assert_equal(fnamemodify(s:src, ':h'), s:computed.fileDirname)
call assert_equal('hello.py', s:computed.fileBasename)
call assert_equal('hello', s:computed.fileBasenameNoExtension)
call assert_equal('py', s:computed.fileExtname)
call assert_equal(s:tmp, s:computed.workspaceRoot)
call assert_equal('/', s:computed.pathSeparator)
call assert_equal(expand('~'), s:computed.userHome)
call assert_equal(s:tmp . '/gadgets', s:computed.gadgetRoot)
call assert_equal(s:tmp . '/hello.py',
      \ vim9debug#templates#ExpandString('${fileDirname}/${fileBasename}',
      \ {'workspaceRoot': s:tmp}))

let $VIM9DEBUG_TEST_ENV = 'sentinel'
call assert_equal('sentinel',
      \ vim9debug#templates#ExpandString('${env:VIM9DEBUG_TEST_ENV}', {}))
unlet $VIM9DEBUG_TEST_ENV

" Computed variable names are advertised for documentation/tests.
let s:names = vim9debug#templates#Computed()
for s:name in ['file', 'fileDirname', 'workspaceRoot', 'gadgetRoot',
      \ 'pathSeparator', 'userHome']
  call assert_true(index(s:names, s:name) >= 0, 'computed missing: ' . s:name)
endfor

" ---------------------------------------------------------------------------
" 4. built-in template catalog
" ---------------------------------------------------------------------------
let s:ids = vim9debug#templates#List()
for s:id in ['python', 'c', 'cpp', 'rust', 'go', 'javascript', 'typescript',
      \ 'bash']
  call assert_true(index(s:ids, s:id) >= 0, 'template missing: ' . s:id)
endfor
call assert_equal(len(s:ids), len(vim9debug#templates#Catalog()))

for s:id in s:ids
  let s:template = vim9debug#templates#Get(s:id)
  call assert_equal(s:id, s:template.id)
  call assert_true(has_key(s:template, 'configuration'))
  call assert_true(has_key(s:template, 'parameters'))
  call assert_true(!empty(vim9debug#gadgets#Get(s:template.gadget)),
        \ 'template ' . s:id . ' points at an unknown gadget')
endfor

call assert_equal(['python'], vim9debug#templates#For('debugpy'))
call assert_true(index(vim9debug#templates#For('vscode-js-debug'), 'bash') >= 0)
call assert_equal({}, vim9debug#templates#Get('does-not-exist'))

" ---------------------------------------------------------------------------
" 5. template -> configuration document
" ---------------------------------------------------------------------------
let s:built = vim9debug#templates#Build('python',
      \ {'parameters': {'args': ['--verbose']}})
call assert_equal(1, s:built.version)
call assert_equal('Python: Launch current file', s:built.default)
let s:entry = s:built.configurations[s:built.default]
call assert_equal('debugpy', s:entry.adapter)
call assert_equal('launch', s:entry.request)
call assert_equal(['--verbose'], s:entry.configuration.args)
call assert_equal(s:src, s:entry.configuration.program)
call assert_equal(getcwd(), s:entry.configuration.cwd)
call assert_equal(v:false, s:entry.configuration.stopOnEntry)
call assert_equal(['--verbose'], s:entry.parameters.args)

let s:rust = vim9debug#templates#Build('rust',
      \ {'configuration': {'stopOnEntry': v:true},
      \  'parameters': {'args': ['--release']}})
let s:rust_entry = s:rust.configurations[s:rust.default]
call assert_equal(v:true, s:rust_entry.configuration.stopOnEntry)
call assert_equal(['--release'], s:rust_entry.configuration.args)
call assert_match('/target/debug/hello$', s:rust_entry.configuration.program)
call assert_equal({}, vim9debug#templates#Build('nope'))

" ---------------------------------------------------------------------------
" 6. .vim9debug.json loading and resolving
" ---------------------------------------------------------------------------
let s:project = s:tmp . '/project'
call mkdir(s:project . '/sub', 'p')
let s:cfg_path = s:project . '/.vim9debug.json'
let s:doc = {
      \ 'version': 1,
      \ 'default': 'Launch',
      \ 'parameters': {'args': ['--top']},
      \ 'configurations': {
      \   'Launch': {
      \     'adapter': 'debugpy',
      \     'request': 'launch',
      \     'parameters': {'args': ['--x']},
      \     'configuration': {
      \       'program': '${file}',
      \       'args': ['*${args}'],
      \       'cwd': '${workspaceRoot}',
      \       'stopOnEntry': v:false,
      \     },
      \   },
      \   'Plain': {
      \     'adapter': 'debugpy',
      \     'program': '${workspaceRoot}/plain.py',
      \   },
      \ }}
call writefile([json_encode(s:doc)], s:cfg_path)

call assert_equal(s:cfg_path, vim9debug#config#Find(s:project . '/sub'))

let s:cfg = vim9debug#config#Load(s:cfg_path)
call assert_true(s:cfg.ok)
call assert_equal('vim9debug', s:cfg.format)
call assert_equal(s:cfg_path, s:cfg.path)
call assert_equal(['Launch', 'Plain'],
      \ sort(vim9debug#config#Names(s:cfg)))
call assert_equal('Launch', vim9debug#config#Default(s:cfg))
call assert_equal('Launch', vim9debug#config#Get(s:cfg).name)

let s:resolved = vim9debug#config#Resolve(s:cfg, 'Launch', {})
call assert_true(s:resolved.ok)
call assert_equal('debugpy', s:resolved.adapter)
call assert_equal('launch', s:resolved.request)
call assert_equal('stdio', s:resolved.transport)
call assert_equal(['python3', '-m', 'debugpy.adapter'], s:resolved.command)
call assert_equal(s:src, s:resolved.launch.program)
call assert_equal(['--x'], s:resolved.launch.args)
call assert_equal(s:project, s:resolved.launch.cwd)
call assert_equal(s:project, s:resolved.cwd)
call assert_equal(['--x'], s:resolved.parameters.args)
call assert_equal([], s:resolved.unresolved)

let s:overridden = vim9debug#config#Resolve(s:cfg, 'Launch',
      \ {'parameters': {'args': ['--y', '--z']},
      \  'configuration': {'stopOnEntry': v:true}})
call assert_equal(['--y', '--z'], s:overridden.launch.args)
call assert_equal(v:true, s:overridden.launch.stopOnEntry)

let s:plain = vim9debug#config#Resolve(s:cfg, 'Plain', {})
call assert_equal(s:project . '/plain.py', s:plain.launch.program)

call assert_equal([], vim9debug#config#Validate(s:cfg))
call assert_false(vim9debug#config#Resolve(s:cfg, 'Missing', {}).ok)

" ---------------------------------------------------------------------------
" 7. .vimspector.json format (adapters section)
" ---------------------------------------------------------------------------
let s:vs_path = s:tmp . '/.vimspector.json'
let s:vs_doc = {
      \ 'adapters': {
      \   'custom-adapter': {
      \     'command': ['${gadgetRoot}/bin/custom-adapter', '--stdio'],
      \     'transport': 'stdio',
      \   },
      \ },
      \ 'configurations': {
      \   'Run': {
      \     'adapter': 'custom-adapter',
      \     'configuration': {'program': '${file}'},
      \   },
      \ },
      \ }
call writefile([json_encode(s:vs_doc)], s:vs_path)

let s:vs = vim9debug#config#Load(s:vs_path)
call assert_true(s:vs.ok)
call assert_equal('vimspector', s:vs.format)
call assert_equal(['Run'], vim9debug#config#Names(s:vs))

let s:vs_resolved = vim9debug#config#Resolve(s:vs, 'Run', {})
call assert_true(s:vs_resolved.ok)
call assert_equal('custom-adapter', s:vs_resolved.adapter)
call assert_equal([s:tmp . '/gadgets/bin/custom-adapter', '--stdio'],
      \ s:vs_resolved.command)
call assert_equal(s:src, s:vs_resolved.launch.program)

" ---------------------------------------------------------------------------
" 8. generation and round-tripping
" ---------------------------------------------------------------------------
let s:gen_path = s:tmp . '/generated.vim9debug.json'
let s:gen = vim9debug#config#Generate('go', s:gen_path, {})
call assert_true(s:gen.ok, 'Generate failed: ' . get(s:gen, 'error', ''))
call assert_equal('go', s:gen.template)
call assert_true(filereadable(s:gen_path))

let s:generated = vim9debug#config#Load(s:gen_path)
call assert_true(s:generated.ok)
call assert_equal('vim9debug', s:generated.format)
call assert_equal(1, len(vim9debug#config#Names(s:generated)))
let s:go = vim9debug#config#Resolve(s:generated, '', {})
call assert_equal('go', s:go.adapter)
call assert_equal('tcp', s:go.transport)
call assert_equal(['dlv', 'dap', '--listen'], s:go.command[:2])
call assert_match('^\${host}:\d\+$', s:go.command[3])
call assert_true(str2nr(s:go.port) > 0)
call assert_equal('debug', s:go.launch.mode)
call assert_equal(s:tmp, s:go.launch.program)
call assert_equal(s:gen_path, s:go.path)

" Existing files are not overwritten unless force is requested.
call assert_false(vim9debug#config#Generate('go', s:gen_path, {}).ok)
call assert_true(vim9debug#config#Generate('go', s:gen_path,
      \ {'force': v:true}).ok)
call assert_false(vim9debug#config#Generate('nope', s:tmp . '/x.json', {}).ok)

let s:all_dir = s:tmp . '/all'
call mkdir(s:all_dir, 'p')
let s:vs_gen_path = s:tmp . '/generated.vimspector.json'
let s:vs_gen = vim9debug#config#GenerateVimspector('python', s:vs_gen_path, {})
call assert_true(s:vs_gen.ok, 'GenerateVimspector failed: ' . get(s:vs_gen, 'error', ''))
call assert_equal('vimspector',
      \ vim9debug#config#Load(s:vs_gen_path).format)
let s:all = vim9debug#config#GenerateAll(s:all_dir, {})
call assert_equal(len(vim9debug#templates#List()), len(s:all))
for s:result in s:all
  call assert_true(s:result.ok, 'GenerateAll failed: ' . get(s:result, 'error', ''))
  call assert_true(filereadable(s:result.path))
endfor

" ---------------------------------------------------------------------------
" 9. encoding and error handling
" ---------------------------------------------------------------------------
let s:encoded = vim9debug#config#Encode(s:built)
call assert_equal("{\n", strpart(s:encoded, 0, 2))
call assert_match('"version": 1', s:encoded)
call assert_equal(s:built, vim9debug#config#Parse(s:encoded).data)
call assert_equal('{"version":1}', vim9debug#config#Encode({'version': 1}, v:false))

call assert_false(vim9debug#config#Parse('{bad json').ok)
call assert_false(vim9debug#config#Load(s:tmp . '/missing.json').ok)
call assert_true(strlen(vim9debug#config#Parse('').error) > 0)
call assert_false(empty(vim9debug#config#Validate({'version': 1})))

" A configuration without an adapter cannot be resolved.
call writefile([json_encode({'configurations': {'X': {'program': 'x'}}})],
      \ s:tmp . '/no-adapter.json')
let s:no_adapter = vim9debug#config#Load(s:tmp . '/no-adapter.json')
call assert_true(s:no_adapter.ok)
call assert_false(vim9debug#config#Resolve(s:no_adapter, 'X', {}).ok)

call s:Cleanup()

" ---------------------------------------------------------------------------
" result
" ---------------------------------------------------------------------------
if !empty(v:errors)
  call writefile(v:errors, '/tmp/vim9debug-test_config_templates.errors')
  cquit 1
endif
call writefile(['PASS'], '/tmp/vim9debug-test_config_templates.log')
