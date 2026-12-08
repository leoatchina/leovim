" vim9debug: behaviour tests for the gadget registry and the installer.
"
" Run with:
"   vim --clean -Nu NONE -Es \
"     -c 'set rtp+=/mnt/users/leo/projects/vim9debug/vim9debug' \
"     -c 'runtime plugin/vim9debug.vim' \
"     -S /mnt/users/leo/projects/vim9debug/vim9debug/tests/test_installer_registry.vim \
"     -c 'qall!'
"
" Covered: the thirteen built-in gadgets, g:vim9debug_custom_gadgets merge
" and override rules, registration validation, command expansion, pinned install
" plans, checksum/staging behaviour, and offline archive installs through jobs.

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
  unlet! g:vim9debug_gadget_root
  unlet! g:vim9debug_custom_gadgets
  call vim9debug#installer#Reset()
  call delete(s:tmp, 'rf')
endfunction

" ---------------------------------------------------------------------------
" 1. the thirteen built-in gadgets, in their documented order
" ---------------------------------------------------------------------------
let s:expected_builtin = ['debugpy', 'vscode-cpptools', 'CodeLLDB', 'delve',
      \ 'vscode-js-debug', 'vscode-java-debug', 'tclpro', 'netcoredbg',
      \ 'vscode-bash-debug', 'vscode-php-debug', 'vscode-firefox-debug',
      \ 'debugger-for-chrome', 'local-lua-debugger-vscode']
let s:names = vim9debug#gadgets#Names()
call assert_equal(s:expected_builtin, s:names)
call assert_equal(s:names, vim9debug#gadgets#BuiltinNames())

for s:name in s:names
  let s:spec = vim9debug#gadgets#Get(s:name)
  call assert_equal(s:name, s:spec.name)
  call assert_true(!empty(s:spec.adapter), s:name . ': no adapter')
  call assert_true(type(s:spec.command) == v:t_list, s:name . ': bad command')
  if s:name ==# 'vscode-java-debug'
    call assert_equal('tcp', s:spec.transport, s:name . ': external tcp transport')
  else
    call assert_true(!empty(s:spec.command), s:name . ': empty command')
  endif
  call assert_true(type(s:spec.languages) == v:t_list, s:name . ': languages')
  call assert_true(type(s:spec.templates) == v:t_list, s:name . ': templates')
  call assert_true(has_key(s:spec, 'install'), s:name . ': no install')
endfor

" The JavaScript gadget is a managed TCP server; the legacy bash variant remains.
let s:js = vim9debug#gadgets#Get('vscode-js-debug')
call assert_equal('tcp', s:js.transport)
call assert_true(has_key(s:js.variants, 'bash'))
call assert_true(index(s:js.variants.bash.templates, 'bash') >= 0)
call assert_true(index(s:js.templates, 'javascript') >= 0)
call assert_equal('bash', vim9debug#gadgets#Variant('vscode-js-debug', 'bash').adapter)
call assert_equal('zip', vim9debug#gadgets#Get('netcoredbg').install.platforms.windows.format)

" Get() returns a copy: mutating it must not corrupt the registry.
let s:copy = vim9debug#gadgets#Get('debugpy')
let s:copy.command[0] = 'mutated'
call assert_equal('python3', vim9debug#gadgets#Get('debugpy').command[0])

call assert_equal({}, vim9debug#gadgets#Get('not-a-gadget'))
call assert_false(vim9debug#gadgets#Has('not-a-gadget'))

" Adapter lookups, including variants.
let s:cpp = vim9debug#gadgets#ByAdapter('cppdbg')
call assert_equal('vscode-cpptools', s:cpp.gadget)
let s:bash = vim9debug#gadgets#ByAdapter('bash')
call assert_equal('vscode-js-debug', s:bash.gadget)
call assert_equal('bash', s:bash.variant)
call assert_equal('bash', s:bash.spec.adapter)
let s:legacy_js = vim9debug#gadgets#ByAdapter('js-debug')
call assert_equal('vscode-js-debug', s:legacy_js.gadget)
call assert_equal('', s:legacy_js.variant)
let s:codelldb = vim9debug#gadgets#ByAdapter('CodeLLDB')
call assert_equal('CodeLLDB', s:codelldb.gadget)
call assert_equal('lldb', s:codelldb.spec.adapter)
let s:delve = vim9debug#gadgets#ByAdapter('delve')
call assert_equal('delve', s:delve.gadget)
call assert_equal('go', s:delve.spec.adapter)
call assert_equal({}, vim9debug#gadgets#ByAdapter('not-an-adapter'))

" Validate() reports missing keys.
call assert_true(index(vim9debug#gadgets#Validate({'name': 'x'}), 'missing required key: adapter') >= 0)
call assert_true(index(vim9debug#gadgets#Validate({'name': 'x', 'adapter': 'x', 'command': []}), 'command must be a non-empty List') >= 0)
call assert_equal([], vim9debug#gadgets#Validate(vim9debug#gadgets#Get('delve')))

" ---------------------------------------------------------------------------
" 2. custom registry merge: override in place, append new names
" ---------------------------------------------------------------------------
let g:vim9debug_custom_gadgets = [
      \ {'name': 'mylang', 'adapter': 'mylang',
      \  'command': ['${gadgetRoot}/bin/mylang-dap'],
      \  'install': {'kind': 'manual'},
      \  'templates': ['mylang'], 'languages': ['mylang']},
      \ {'name': 'debugpy', 'adapter': 'debugpy',
      \  'command': ['python3', '-m', 'debugpy.adapter', '--custom'],
      \  'install': {'kind': 'pip', 'package': 'debugpy'},
      \  'templates': ['python'], 'languages': ['python']},
      \ ]

let s:merged = vim9debug#gadgets#Names()
call assert_equal(14, len(s:merged))
call assert_equal('debugpy', s:merged[0])
call assert_equal('mylang', s:merged[13])
call assert_equal(['python3', '-m', 'debugpy.adapter', '--custom'],
      \ vim9debug#gadgets#Get('debugpy').command)
call assert_equal('debugpy', vim9debug#gadgets#Get('debugpy').adapter)

" The dictionary form of g:vim9debug_custom_gadgets is accepted too.
let g:vim9debug_custom_gadgets = {
      \ 'dictgadget': {
      \   'adapter': 'dictgadget',
      \   'command': ['dictgadget-dap'],
      \   'install': {'kind': 'manual'},
      \ },
      \ }
call assert_true(index(vim9debug#gadgets#Names(), 'dictgadget') >= 0)
call assert_equal('dictgadget', vim9debug#gadgets#Get('dictgadget').name)

" Invalid entries are skipped and reported; the built-ins stay intact.
let g:vim9debug_custom_gadgets = [
      \ {'adapter': 'nameless'},
      \ {'name': 'badcmd'},
      \ {'name': 'okgadget', 'adapter': 'okgadget',
      \  'command': ['okgadget-dap'], 'install': {'kind': 'manual'}},
      \ ]
let s:names = vim9debug#gadgets#Names()
call assert_equal(14, len(s:names))
call assert_true(index(s:names, 'okgadget') >= 0)
let s:errors = vim9debug#gadgets#Errors()
call assert_equal(2, len(s:errors))
call assert_match('missing name', s:errors[0])
call assert_match('badcmd', s:errors[1])

" ---------------------------------------------------------------------------
" 3. Register() (the programmatic extension point)
" ---------------------------------------------------------------------------
unlet! g:vim9debug_custom_gadgets
call assert_true(vim9debug#installer#Register({
      \ 'name': 'registered', 'adapter': 'registered',
      \ 'command': ['registered-dap'],
      \ 'install': {'kind': 'manual'},
      \ 'templates': ['registered'], 'languages': ['registered'],
      \ }))
call assert_true(index(vim9debug#gadgets#Names(), 'registered') >= 0)
call assert_false(vim9debug#installer#Register({'name': 'incomplete'}))

" Registering the same name twice updates the entry instead of duplicating it.
call assert_true(vim9debug#installer#Register({
      \ 'name': 'registered', 'adapter': 'registered',
      \ 'command': ['registered-dap', '--v2'],
      \ 'install': {'kind': 'manual'},
      \ }))
call assert_equal(['registered-dap', '--v2'],
      \ vim9debug#installer#Command('registered'))
call assert_equal(14, len(vim9debug#gadgets#Names()))

" ---------------------------------------------------------------------------
" 4. command resolution and installed state
" ---------------------------------------------------------------------------
let g:vim9debug_custom_gadgets = [
      \ {'name': 'mylang', 'adapter': 'mylang',
      \  'command': ['${gadgetRoot}/bin/mylang-dap', '--stdio'],
      \  'install': {'kind': 'manual'}},
      \ ]
call assert_equal([s:tmp . '/gadgets/mylang/bin/mylang-dap', '--stdio'],
      \ vim9debug#installer#Command('mylang'))
call assert_equal(s:tmp . '/gadgets', vim9debug#installer#Root())
call assert_equal(s:tmp . '/gadgets/mylang', vim9debug#gadgets#Dir('mylang'))

call assert_false(vim9debug#installer#Installed('mylang'))
call assert_false(vim9debug#installer#Installed('debugpy'))
call assert_false(vim9debug#installer#Installed('not-a-gadget'))
call assert_equal('missing', vim9debug#installer#Status('mylang').state)

" An existing marker is reported with its metadata.
let s:marker_dir = s:tmp . '/gadgets/preinstalled'
call mkdir(s:marker_dir, 'p')
call writefile([json_encode({'name': 'preinstalled', 'adapter': 'pre',
      \ 'version': '1.2.3'})], s:marker_dir . '/.installed')
let g:vim9debug_custom_gadgets = [
      \ {'name': 'preinstalled', 'adapter': 'pre',
      \  'command': ['pre-dap'], 'install': {'kind': 'manual'}},
      \ ]
let s:info = vim9debug#installer#Info('preinstalled')
call assert_true(s:info.installed)
call assert_equal('1.2.3', s:info.version)
call assert_equal('installed', vim9debug#installer#Status('preinstalled').state)

" A gadget-local binary wins over the PATH lookup (delve installs into bin/).
let s:dlv = s:tmp . '/gadgets/delve/bin/dlv'
call mkdir(fnamemodify(s:dlv, ':h'), 'p')
call writefile(['#!/bin/sh'], s:dlv)
call setfperm(s:dlv, 'rwxr-xr-x')
call assert_equal([s:dlv, 'dap', '--listen', '${host}:${port}'],
      \ vim9debug#gadgets#Command('delve'))
call assert_equal('tcp', vim9debug#gadgets#Get('delve').transport)
call delete(s:dlv)

" ---------------------------------------------------------------------------
" 5. install plans for every built-in kind (no network access)
" ---------------------------------------------------------------------------
let s:plan = vim9debug#installer#Plan('debugpy', {})
call assert_equal('', s:plan.error)
call assert_equal(4, len(s:plan.stages))
call assert_equal(['python3', '-m', 'pip', 'install',
      \ '--disable-pip-version-check', '--no-input', '--target',
      \ s:tmp . '/gadgets/debugpy.install/payload', 'debugpy==1.8.22'],
      \ s:plan.stages[1].command)

let s:plan = vim9debug#installer#Plan('delve', {})
call assert_equal(['go', 'install', 'github.com/go-delve/delve/cmd/dlv@v1.27.2'],
      \ s:plan.stages[1].command)
call assert_equal(s:tmp . '/gadgets/delve.install/payload/bin', s:plan.stages[1].env.GOBIN)

let s:plan = vim9debug#installer#Plan('vscode-cpptools', {})
call assert_equal(7, len(s:plan.stages))
call assert_equal('curl', s:plan.stages[1].command[0])
call assert_equal('verify-sha256', s:plan.stages[2].action)
call assert_equal('unzip', s:plan.stages[3].command[0])
call assert_match('cpptools-linux-x64.vsix', join(s:plan.stages[1].command, ' '))

let s:plan = vim9debug#installer#Plan('vscode-js-debug', {})
call assert_equal('curl', s:plan.stages[1].command[0])
call assert_match('js-debug-dap-v1.140.1.tar.gz', join(s:plan.stages[1].command, ' '))
call assert_equal('verify-sha256', s:plan.stages[2].action)
call assert_equal('tar', s:plan.stages[3].command[0])
call assert_equal('publish', s:plan.stages[-1].action)

let s:plan = vim9debug#installer#Plan('vscode-java-debug', {})
call assert_equal('', s:plan.error)
call assert_equal('verify-sha256', s:plan.stages[2].action)
call assert_equal('sh', s:plan.stages[3].command[0])
call assert_match('zip.gz', s:plan.stages[3].label)

let s:plan = vim9debug#installer#Plan('tclpro', {})
call assert_equal('', s:plan.error)
call assert_equal('git', s:plan.stages[1].command[0])
call assert_equal('d322dc8850d1fd6a67465137fb47e42a849c879a',
      \ s:plan.stages[2].command[-1])
call assert_equal(['make'], s:plan.stages[6].command)

let s:plan = vim9debug#installer#Plan('local-lua-debugger-vscode', {})
call assert_equal('', s:plan.error)
call assert_equal('d51ee2907b02d630be0fd62d243de184e26ad431',
      \ s:plan.stages[2].command[-1])
call assert_equal(['npm', 'run', 'build'], s:plan.stages[6].command)

for s:gadget_name in s:expected_builtin
  let s:gadget_plan = vim9debug#installer#Plan(s:gadget_name, {})
  call assert_equal('', s:gadget_plan.error, s:gadget_name . ': plan error')
  call assert_true(len(s:gadget_plan.stages) >= 4, s:gadget_name . ': incomplete plan')
  call assert_equal('publish', s:gadget_plan.stages[-1].action)
endfor

let s:plan = vim9debug#installer#Plan('not-a-gadget', {})
call assert_match('unknown gadget', s:plan.error)
call assert_equal([], s:plan.stages)

let g:vim9debug_custom_gadgets = [
      \ {'name': 'plainmanual', 'adapter': 'plainmanual',
      \  'command': ['plainmanual-dap'], 'install': {'kind': 'manual'}},
      \ ]
let s:plan = vim9debug#installer#Plan('plainmanual', {})
call assert_match('no installer', s:plan.error)
call assert_equal('error', vim9debug#installer#Install('plainmanual', {}).status)
call assert_equal('error', vim9debug#installer#Install('not-a-gadget', {}).status)

" A user supplied install command is used verbatim by the planner.
let g:vim9debug_custom_gadgets = [
      \ {'name': 'customcmd', 'adapter': 'customcmd',
      \  'command': ['customcmd-dap'],
      \  'install': {'kind': 'manual',
      \              'command': ['sh', '-c', 'echo installed']}},
      \ ]
let s:plan = vim9debug#installer#Plan('customcmd', {})
call assert_equal(['sh', '-c', 'echo installed'], s:plan.stages[0].command)

" ---------------------------------------------------------------------------
" 6. executable dependency precheck before jobs start
" ---------------------------------------------------------------------------
let s:missing_tool = 'vim9debug-installer-tool-that-does-not-exist'
let s:missing_plan = {'stages': [
      \ {'command': [s:missing_tool, '--install']},
      \ {'command': ['sh', '-c', 'true']},
      \ ]}
call assert_equal([s:missing_tool],
      \ vim9debug#installer#MissingTools(s:missing_plan))
let s:check = vim9debug#installer#Check(s:missing_plan)
call assert_false(s:check.ok)
call assert_equal([s:missing_tool], s:check.missing)
call assert_match('missing dependencies', s:check.error)

let s:check = vim9debug#installer#Check(
      \ {'stages': [{'command': ['sh', '-c', 'true']}]})
call assert_true(s:check.ok)
call assert_equal('', s:check.error)
call assert_equal([], s:check.missing)

let g:vim9debug_custom_gadgets = [
      \ {'name': 'missingdeps', 'adapter': 'missingdeps',
      \  'command': ['missingdeps-dap'],
      \  'install': {'kind': 'manual',
      \              'command': [s:missing_tool, '--install']}},
      \ ]
let s:missing_install = vim9debug#installer#Install('missingdeps', {})
call assert_equal('error', s:missing_install.status)
call assert_match('missing dependencies', s:missing_install.error)
call assert_equal('error', vim9debug#installer#Status('missingdeps').state)

" ---------------------------------------------------------------------------
" 7. offline archive install through an asynchronous job
" ---------------------------------------------------------------------------
let s:src = s:tmp . '/src'
call mkdir(s:src . '/extension/bin', 'p')
call writefile(['#!/bin/sh', 'echo fake adapter'],
      \ s:src . '/extension/bin/fakeadapter')
let s:archive = s:tmp . '/fake-adapter.tar.gz'
call system('tar -czf ' . shellescape(s:archive) . ' -C ' . shellescape(s:src)
      \ . ' extension')
call assert_equal(0, v:shell_error, 'failed to build the test archive')

let g:vim9debug_custom_gadgets = [
      \ {'name': 'archgadget', 'adapter': 'arch',
      \  'command': ['${gadgetRoot}/extension/bin/fakeadapter'],
      \  'install': {'kind': 'archive'}},
      \ {'name': 'failgadget', 'adapter': 'fail',
      \  'command': ['${gadgetRoot}/extension/bin/fakeadapter'],
      \  'install': {'kind': 'archive'}},
      \ ]

let s:job = vim9debug#installer#InstallArchive('archgadget', s:archive, {})
call assert_true(index(['running', 'ok'], s:job.status) >= 0,
      \ 'unexpected job status: ' . s:job.status)
call assert_true(vim9debug#installer#Wait(15000), 'archive install timed out')

let s:last = vim9debug#installer#LastJob()
call assert_equal('archgadget', s:last.name)
call assert_equal('ok', s:last.status, get(s:last, 'error', ''))
call assert_true(filereadable(
      \ s:tmp . '/gadgets/archgadget/extension/bin/fakeadapter'))
call assert_true(vim9debug#installer#Installed('archgadget'))
let s:status = vim9debug#installer#Status('archgadget')
call assert_equal('installed', s:status.state)
call assert_equal('arch', s:status.adapter)
call assert_true(filereadable(s:status.marker))
call assert_equal('installed', vim9debug#installer#Install('archgadget', {}).status)

" Reinstalling with force runs the chain again (and ignores the marker).
let g:vim9debug_custom_gadgets = [
      \ {'name': 'archgadget', 'adapter': 'arch',
      \  'command': ['${gadgetRoot}/extension/bin/fakeadapter'],
      \  'install': {'kind': 'archive'}},
      \ ]
let s:again = vim9debug#installer#InstallArchive('archgadget', s:archive, {})
call assert_true(index(['running', 'ok'], s:again.status) >= 0)
call assert_true(vim9debug#installer#Wait(15000))
call assert_equal('ok', vim9debug#installer#LastJob().status)

" A failing extraction reports the failure instead of hanging.
let g:vim9debug_custom_gadgets = [
      \ {'name': 'failgadget', 'adapter': 'fail',
      \  'command': ['${gadgetRoot}/extension/bin/fakeadapter'],
      \  'install': {'kind': 'archive'}},
      \ ]
let s:bad = vim9debug#installer#InstallArchive('failgadget',
      \ s:tmp . '/does-not-exist.tar.gz', {})
call assert_true(index(['running', 'ok', 'error'], s:bad.status) >= 0)
call assert_true(vim9debug#installer#Wait(15000))
let s:failed = vim9debug#installer#LastJob()
call assert_equal('failgadget', s:failed.name)
call assert_equal('error', s:failed.status)
call assert_match('failed', s:failed.error)
call assert_false(vim9debug#installer#Installed('failgadget'))
call assert_equal('error', vim9debug#installer#Status('failgadget').state)

" A checksum mismatch stops before extraction and never publishes a payload.
let s:bad_checksum = vim9debug#installer#InstallArchive('vscode-js-debug', s:archive, {})
call assert_true(vim9debug#installer#Wait(15000))
let s:bad_checksum_job = vim9debug#installer#LastJob()
call assert_equal('vscode-js-debug', s:bad_checksum_job.name)
call assert_equal('error', s:bad_checksum_job.status)
call assert_match('checksum mismatch', s:bad_checksum_job.error)
call assert_false(filereadable(
      \ s:tmp . '/gadgets/vscode-js-debug/js-debug/src/dapDebugServer.js'))

" A failed forced reinstall keeps the previously published archgadget intact.
let g:vim9debug_custom_gadgets = [
      \ {'name': 'archgadget', 'adapter': 'arch',
      \  'command': ['${gadgetRoot}/extension/bin/fakeadapter'],
      \  'install': {'kind': 'archive'}},
      \ ]
let s:rollback = vim9debug#installer#InstallArchive('archgadget',
      \ s:tmp . '/does-not-exist-either.tar.gz', {})
call assert_true(vim9debug#installer#Wait(15000))
call assert_equal('error', vim9debug#installer#LastJob().status)
call assert_true(filereadable(
      \ s:tmp . '/gadgets/archgadget/extension/bin/fakeadapter'))
call assert_true(vim9debug#installer#Installed('archgadget'))

" Jobs() exposes every run; Reset() clears them.
call assert_true(len(vim9debug#installer#Jobs()) >= 3)
call assert_equal(0, vim9debug#installer#Running())
call vim9debug#installer#Reset()
call assert_equal([], vim9debug#installer#Jobs())

" ---------------------------------------------------------------------------
" 8. commands and completion
" ---------------------------------------------------------------------------
call assert_equal(2, exists(':Vim9DebugInstall'))
call assert_equal(2, exists(':Vim9DebugUpdate'))
call assert_true(index(vim9debug#installer#Complete('de', '', 2), 'debugpy') >= 0)
call assert_equal(vim9debug#gadgets#Names(),
      \ vim9debug#installer#Complete('', '', 0))

call s:Cleanup()

" ---------------------------------------------------------------------------
" result
" ---------------------------------------------------------------------------
if !empty(v:errors)
  call writefile(v:errors, '/tmp/vim9debug-test_installer_registry.errors')
  cquit 1
endif
call writefile(['PASS'], '/tmp/vim9debug-test_installer_registry.log')
