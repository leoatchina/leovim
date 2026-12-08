vim9script
# vim9debug: full behaviour test entry point.
#
# Run the whole suite (this is the acceptance entry point):
#
#   vim --clean -Nu NONE -Es \
#     -c 'set rtp+=/mnt/users/leo/projects/vim9debug/vim9debug' \
#     -c 'runtime plugin/vim9debug.vim' \
#     -S /mnt/users/leo/projects/vim9debug/vim9debug/tests/run_all.vim \
#     -c 'qall!'
#
# Every individual test file is executed in its own `vim --clean` process, so
# the state of one suite can never leak into the next one.  This wrapper then
# audits the plugin sources for any +python / +python3 usage and checks that
# the shipped documentation still states the supported gadget set, the Vim 9.1
# requirement and the non-goals.
#
# Exit code: 0 when every suite passed and nothing was found, 1 otherwise.
# A copy of the report is written to /tmp/vim9debug-run_all.log (override
# with g:vim9debug_test_report).
#
# Narrow the run to some suites (substring match on the file name) with
#
#   VIM9DEBUG_TEST_ONLY=ui,dap vim ... -S tests/run_all.vim
#
# Note: Vim in -Es mode records assert failures in v:errors without changing
# the exit code, which is why every test file ends with `cquit 1` when v:errors
# is non-empty.  This wrapper relies on those exit codes.
const ROOT: string = fnamemodify(expand('<sfile>:p'), ':h:h')
const REPORT_DEFAULT: string = '/tmp/vim9debug-run_all.log'
const TAIL_LINES = 12

const SUITES: list<dict<any>> = [
  {
    file: 'test_ui_layout.vim',
    label: 'UI shell: layout, WinBar, signs, popups, cleanup',
    errors: '/tmp/vim9debug-test_ui_layout.errors',
    needs_python: false,
  },
  {
    file: 'test_config_templates.vim',
    label: 'Configuration files and ${...} template expansion',
    errors: '/tmp/vim9debug-test_config_templates.errors',
    needs_python: false,
  },
  {
    file: 'test_installer_registry.vim',
    label: 'Gadget registry and asynchronous installer',
    errors: '/tmp/vim9debug-test_installer_registry.errors',
    needs_python: false,
  },
  {
    file: 'test_dap_and_hooks.vim',
    label: 'DAP framing, transports and variable hooks (mock adapter)',
    errors: '/tmp/vim9debug-test_dap.errors',
    needs_python: true,
  },
  {
    file: 'test_spec_contract.vim',
    label: 'Specification contract: Vim9-only, naming, commands, gadget scope',
    errors: '/tmp/vim9debug-test_spec_contract.errors',
    needs_python: false,
  },
]

# The same surface the acceptance gate greps for.  Patterns use very magic
# mode; the single-quote doubling below is Vim's escape for a literal quote.
const PY_PATTERNS: list<string> = [
  '\vhas\([''"]python',
  '\vpy3?file',
  '\vpython3? <<',
  '\vpyxeval',
  '\vpy3eval',
]

# Documentation contract: these strings must appear in README.md and in
# doc/vim9debug.txt (the built-in gadget names are part of the accepted scope
# decision and must never be silently widened or narrowed).
const DOC_TOKENS: list<string> = [
  'Vim 9.1',
  'Neovim',
  'debugpy',
  'vscode-cpptools',
  'CodeLLDB',
  'delve',
  'vscode-js-debug',
  'g:vim9debug_custom_gadgets',
]

def Selected(file: string): bool
  var only = $VIM9DEBUG_TEST_ONLY
  if only == ''
    return true
  endif
  for part in split(only, ',')
    var name = trim(part)
    if name != '' && stridx(file, name) >= 0
      return true
    endif
  endfor
  return false
enddef

def ShellCommand(parts: list<string>): string
  var escaped: list<string> = []
  for part in parts
    escaped->add(shellescape(part))
  endfor
  return join(escaped, ' ')
enddef

def SuiteCommand(file: string): string
  var vim = v:progpath == '' ? 'vim' : v:progpath
  return ShellCommand([
    vim, '--clean', '-Nu', 'NONE', '-Es',
    '-c', 'set rtp+=' .. ROOT,
    '-c', 'runtime plugin/vim9debug.vim',
    '-S', ROOT .. '/tests/' .. file,
    '-c', 'qall!',
  ])
enddef

def Tail(lines: list<string>): list<string>
  var kept: list<string> = []
  var start = len(lines) - TAIL_LINES
  if start < 0
    start = 0
  endif
  var index = start
  while index < len(lines)
    kept->add(lines[index])
    index += 1
  endwhile
  return kept
enddef

def NonEmpty(lines: list<string>): list<string>
  var kept: list<string> = []
  for line in lines
    if line != ''
      kept->add(line)
    endif
  endfor
  return kept
enddef

def RunSuite(suite: dict<any>): dict<any>
  var file: string = get(suite, 'file', '')
  var needs_python: bool = get(suite, 'needs_python', false)
  if needs_python && !executable('python3')
    return {status: 'SKIP', seconds: 0.0, detail: 'python3 not available'}
  endif
  var errors_file: string = get(suite, 'errors', '')
  if errors_file != '' && filereadable(errors_file)
    delete(errors_file)
  endif
  var start = reltime()
  var redirect = has('win32') ? ' 2>&1' : ' 2>&1 < /dev/null'
  var output = system(SuiteCommand(file) .. redirect)
  var seconds = reltimefloat(reltime(start))
  var code = v:shell_error
  var detail = ''
  if code != 0
    var lines: list<string> = []
    if errors_file != '' && filereadable(errors_file)
      lines = readfile(errors_file)
    endif
    if empty(lines)
      lines = split(output, "\n")
    endif
    detail = join(Tail(NonEmpty(lines)), ' | ')
  endif
  return {
    status: code == 0 ? 'PASS' : 'FAIL',
    seconds: seconds,
    detail: detail,
  }
enddef

# ---------------------------------------------------------------- audit

def AuditFiles(): list<string>
  var patterns = ['plugin/*.vim', 'plugin/**/*.vim',
    'autoload/*.vim', 'autoload/**/*.vim']
  var seen: dict<bool> = {}
  var files: list<string> = []
  for pattern in patterns
    for file in globpath(ROOT, pattern, false, true)
      if !has_key(seen, file)
        seen[file] = true
        files->add(file)
      endif
    endfor
  endfor
  sort(files)
  return files
enddef

# Returns one "file:line: text" entry per finding.
def Audit(): list<string>
  var findings: list<string> = []
  for file in AuditFiles()
    var lnum = 0
    for line in readfile(file)
      lnum += 1
      for pattern in PY_PATTERNS
        if line =~# pattern
          findings->add(fnamemodify(file, ':p') .. ':' .. lnum .. ': '
            .. trim(line))
          break
        endif
      endfor
    endfor
  endfor
  return findings
enddef

# Returns one "document: problem" entry per documentation problem.
def CheckDocs(): list<string>
  var problems: list<string> = []
  for rel in ['README.md', 'doc/vim9debug.txt']
    var path = ROOT .. '/' .. rel
    if !filereadable(path)
      problems->add(rel .. ': missing')
      continue
    endif
    var text = join(readfile(path), "\n")
    for token in DOC_TOKENS
      if stridx(text, token) < 0
        problems->add(rel .. ': does not mention ' .. token)
      endif
    endfor
    if text !~? 'non-goal'
      problems->add(rel .. ': does not state the non-goals')
    endif
  endfor
  return problems
enddef

# ---------------------------------------------------------------- main

var logpath: string = REPORT_DEFAULT
if exists('g:vim9debug_test_report')
  logpath = get(g:, 'vim9debug_test_report', REPORT_DEFAULT)
endif

var report: list<string> = []
report->add('vim9debug test suite')
report->add('root: ' .. ROOT)
report->add('vim:  ' .. v:version .. ' (' .. v:progpath .. ')')
if $VIM9DEBUG_TEST_ONLY != ''
  report->add('filter: ' .. $VIM9DEBUG_TEST_ONLY)
endif
report->add('')

var failures = 0
var passed = 0
var skipped = 0
var ran = 0

if !filereadable(ROOT .. '/plugin/vim9debug.vim')
  report->add('FATAL: plugin/vim9debug.vim not found under ' .. ROOT)
  writefile(report, logpath)
  for line in report
    echomsg line
  endfor
  cquit 1
endif

report->add('suites')
for suite in SUITES
  var file: string = get(suite, 'file', '')
  if !Selected(file)
    continue
  endif
  if !filereadable(ROOT .. '/tests/' .. file)
    failures += 1
    ran += 1
    report->add(printf('  [FAIL] %-30s missing test file', file))
    continue
  endif
  ran += 1
  var result = RunSuite(suite)
  var status: string = get(result, 'status', 'FAIL')
  if status ==# 'PASS'
    passed += 1
  elseif status ==# 'SKIP'
    skipped += 1
  else
    failures += 1
  endif
  var seconds: float = get(result, 'seconds', 0.0)
  var label: string = get(suite, 'label', '')
  report->add(printf('  [%s] %-30s %5.1fs  %s', status, file, seconds, label))
  var detail: string = get(result, 'detail', '')
  if detail != ''
    report->add('         ' .. detail)
  endif
endfor

if ran == 0
  failures += 1
  report->add('  [FAIL] no suite selected (check VIM9DEBUG_TEST_ONLY)')
endif

report->add('')
var audit_files = len(AuditFiles())
var findings = Audit()
if empty(findings)
  report->add(printf('audit (+python): %d files scanned, 0 findings',
    audit_files))
else
  failures += 1
  report->add(printf('audit (+python): %d files scanned, %d findings',
    audit_files, len(findings)))
  for finding in findings
    report->add('  ' .. finding)
  endfor
endif

report->add('')
var problems = CheckDocs()
if empty(problems)
  report->add('audit (documentation): README.md and doc/vim9debug.txt in sync')
else
  failures += 1
  report->add('audit (documentation): ' .. len(problems) .. ' problem(s)')
  for problem in problems
    report->add('  ' .. problem)
  endfor
endif

report->add('')
var summary = printf('RESULT: %s  (%d/%d suites passed',
  failures == 0 ? 'PASS' : 'FAIL', passed, ran)
if skipped > 0
  summary ..= printf(', %d skipped', skipped)
endif
summary ..= ')'
report->add(summary)
report->add('skipped: ' .. skipped)
var machine = {
  suites_passed: passed,
  suites_ran: ran,
  failures: failures,
  skipped: skipped,
  audit_findings: len(findings),
  doc_problems: len(problems),
}
report->add('json: ' .. json_encode(machine))
report->add('report: ' .. logpath)

writefile(report, logpath)
for line in report
  echomsg line
endfor

if failures > 0
  cquit 1
endif
qall!
