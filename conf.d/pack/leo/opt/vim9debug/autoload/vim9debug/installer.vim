vim9script
# vim9debug: gadget installer.
#
# Installs the thirteen built-in debug adapters, plus any gadget registered
# through g:vim9debug_custom_gadgets, under g:vim9debug_gadget_root (default:
# ~/.vim9debug/gadgets).  Everything is asynchronous: Install() starts a job
# chain and returns immediately, :Vim9DebugInstall does the same, and the job
# status is observable through Jobs()/Status()/Wait().
#
# Install kinds (see gadgets#InstallKinds()):
#   pip      python3 -m pip install --target <staging> <package>
#   go       env GOBIN=<staging>/bin go install <package>@<pinned-version>
#   npm      npm install --prefix <staging> <package>
#   git      clone a pinned ref, initialise submodules and run build stages
#   archive  download/verify/extract a pinned archive into a staging area
#   manual   nothing to install: the user is expected to provide the command
#
# Network archives are verified before extraction when the gadget supplies a
# SHA-256 checksum.  Staging is always a sibling directory of the final gadget
# directory; the old installation is renamed aside only while the verified
# payload is published.  A failure before publication therefore preserves the
# previous install.
#
# A successful install writes <dir>/.installed (JSON metadata); Installed() and
# Status() read that marker.  Nothing is written outside the gadget root.

const MARKER = '.installed'
const DOWNLOAD_DIR = 'download'

var s_jobs: list<dict<any>> = []

def Message(text: string, is_error: bool = false): void
  try
    vim9debug#ui#Message(text, is_error)
  catch
    if is_error
      echohl ErrorMsg
    endif
    echomsg 'vim9debug: ' .. text
    if is_error
      echohl None
    endif
  endtry
enddef

def AsString(value: any, fallback: string = ''): string
  return type(value) == v:t_string ? value : fallback
enddef

def AsList(value: any): list<any>
  if type(value) == v:t_list
    return value
  endif
  if type(value) == v:t_string && value != ''
    return [value]
  endif
  return []
enddef

def MarkerPath(name: string): string
  return vim9debug#gadgets#Dir(name) .. '/' .. MARKER
enddef

def WorkPath(dir: string): string
  return dir .. '.install'
enddef

def PayloadPath(dir: string): string
  return WorkPath(dir) .. '/payload'
enddef

def BackupPath(dir: string): string
  return dir .. '.backup'
enddef

legacy def vim9debug#installer#Root(): string
  return vim9debug#gadgets#GadgetRoot()
enddef

legacy def vim9debug#installer#Installed(name: string): bool
  if vim9debug#gadgets#Get(name) == {}
    return false
  endif
  return filereadable(MarkerPath(name))
enddef

legacy def vim9debug#installer#Info(name: string): dict<any>
  var marker = MarkerPath(name)
  var info: dict<any> = {
    name: name,
    dir: vim9debug#gadgets#Dir(name),
    installed: filereadable(marker),
    marker: marker,
  }
  if info.installed
    try
      var lines = readfile(marker)
      if !empty(lines)
        var parsed = json_decode(join(lines, "\n"))
        if type(parsed) == v:t_dict
          info->extend(parsed)
        endif
      endif
    catch
      info.marker_error = v:exception
    endtry
  endif
  return info
enddef

# ---------------------------------------------------------------- stages

def PipVersionSuffix(install: dict<any>): string
  var version = AsString(get(install, 'version', ''))
  return version == '' ? '' : '==' .. version
enddef

def NpmVersionSuffix(install: dict<any>): string
  var version = AsString(get(install, 'version', ''))
  return version == '' ? '' : '@' .. version
enddef

def PackageName(spec: dict<any>, install: dict<any>): string
  return AsString(get(install, 'package', get(install, 'module', spec.name)))
enddef

def GoPackageName(spec: dict<any>, install: dict<any>): string
  var package = PackageName(spec, install)
  if package =~# '@'
    return package
  endif
  var version = substitute(AsString(get(install, 'version', '')), '^v', '', '')
  return version == '' ? package : package .. '@v' .. version
enddef

def ExtractStage(archive: string, dir: string): dict<any>
  var lower = tolower(archive)
  if lower =~# '\.\(zip\|vsix\)$'
    return {command: ['unzip', '-q', '-o', archive, '-d', dir], label: 'extract'}
  endif
  return {command: ['tar', '-xf', archive, '-C', dir], label: 'extract'}
enddef

def DownloadName(url: string): string
  var name = fnamemodify(url, ':t')
  name = substitute(name, '?.*$', '', '')
  if name == '' || name ==# '.'
    name = 'download'
  endif
  return name
enddef

def InferFormat(path: string, explicit: string = ''): string
  if explicit != ''
    return tolower(explicit)
  endif
  var lower = tolower(path)
  if lower =~# '\.\(vsix\|zip\)\.gz$'
    return 'zip.gz'
  endif
  if lower =~# '\.\(vsix\|zip\)$'
    return 'zip'
  endif
  return 'tar'
enddef

legacy def vim9debug#installer#HostPlatform(): string
  var machine = ''
  try
    machine = tolower(trim(system('uname -m')))
  catch
    machine = ''
  endtry
  var arm64 = machine =~# '\v^(aarch64|arm64)'
  var armv7 = machine =~# '\v^(armv7|armhf)'
  if has('win32') || has('win64')
    return arm64 ? 'windows_arm64' : 'windows'
  endif
  if has('macunix') || has('osx')
    return arm64 ? 'macos_arm64' : 'macos'
  endif
  if arm64
    return 'linux_arm64'
  endif
  if armv7
    return 'linux_armv7'
  endif
  return 'linux'
enddef

# Merge the shared install metadata with the host-specific file_name/checksum
# block.  Non-host platforms remain in the registry definition but are not
# claimed as verified platforms.
def PlatformInstall(install: dict<any>): dict<any>
  var result = deepcopy(install)
  var platforms = get(result, 'platforms', {})
  if type(platforms) != v:t_dict || empty(platforms)
    return result
  endif
  remove(result, 'platforms')
  var host = vim9debug#installer#HostPlatform()
  if !has_key(platforms, host)
    result.unsupported_platform = host
    return result
  endif
  for [key, value] in items(platforms[host])
    result[key] = deepcopy(value)
  endfor
  result.platform = host
  return result
enddef

def SubstituteInstallTokens(text: string, values: dict<any>): string
  var result = text
  for [key, value] in items(values)
    if type(value) == v:t_string || type(value) == v:t_number
      var replacement = escape(AsString(value), '\&')
      result = substitute(result, '\${' .. key .. '}', replacement, 'g')
    endif
  endfor
  return result
enddef

def ExpandStageTokens(value: any, work: string, payload: string, dir: string): any
  if type(value) == v:t_string
    var result = substitute(value, '\${work}', escape(work, '\&'), 'g')
    result = substitute(result, '\${payload}', escape(payload, '\&'), 'g')
    result = substitute(result, '\${gadgetDir}', escape(dir, '\&'), 'g')
    result = substitute(result, '\${gadgetRoot}', escape(dir, '\&'), 'g')
    return result
  endif
  if type(value) == v:t_list
    var copy_list: list<any> = []
    for item in value
      copy_list->add(ExpandStageTokens(item, work, payload, dir))
    endfor
    return copy_list
  endif
  if type(value) == v:t_dict
    var copy_dict: dict<any> = {}
    for [key, item] in items(value)
      copy_dict[key] = ExpandStageTokens(item, work, payload, dir)
    endfor
    return copy_dict
  endif
  return value
enddef

def AddBuildStages(stages: list<dict<any>>, install: dict<any>, work: string, payload: string, dir: string): void
  for raw in AsList(get(install, 'build', []))
    if type(raw) == v:t_dict
      stages->add(ExpandStageTokens(raw, work, payload, dir))
    elseif type(raw) == v:t_list
      stages->add({command: ExpandStageTokens(raw, work, payload, dir)})
    endif
  endfor
enddef

def AddVerifyAndPublish(stages: list<dict<any>>, install: dict<any>): void
  var entries = AsList(get(install, 'entry', []))
  if !empty(entries)
    stages->add({action: 'check-entry', entries: entries, label: 'check adapter entry'})
  endif
  stages->add({action: 'publish', label: 'publish'})
enddef

# Build the job chain for a gadget.  Returns {'stages': [...], 'error': ''}.
legacy def vim9debug#installer#Plan(name: string, options: dict<any> = {}): dict<any>
  var spec = vim9debug#gadgets#Get(name)
  if empty(spec)
    return {stages: [], error: 'unknown gadget: ' .. name}
  endif
  var dir = vim9debug#gadgets#Dir(name)
  var raw_install: dict<any> = get(spec, 'install', {})
  if type(raw_install) != v:t_dict
    return {stages: [], error: 'gadget ' .. name .. ' has an invalid install description'}
  endif
  var kind = AsString(get(raw_install, 'kind', 'manual'))

  # A custom gadget may provide its own install command chain.  This extension
  # point keeps its historic direct-in-place behaviour and is not staged.
  var custom = AsList(get(raw_install, 'command', []))
  if !empty(custom)
    return {
      stages: [{command: custom,
        cwd: AsString(get(raw_install, 'cwd', '')),
        env: get(raw_install, 'env', {})}],
      error: '',
      staged: false,
      dir: dir,
    }
  endif

  if kind ==# 'manual'
    return {stages: [], error: 'gadget ' .. name .. ' has no installer (kind: manual)'}
  endif
  if index(['pip', 'go', 'npm', 'git', 'archive'], kind) < 0
    return {stages: [], error: 'unknown install kind for ' .. name .. ': ' .. kind}
  endif

  var install = PlatformInstall(raw_install)
  if has_key(install, 'unsupported_platform')
    return {stages: [], error: 'gadget ' .. name .. ' has no archive for platform '
      .. AsString(install.unsupported_platform)}
  endif

  var work = WorkPath(dir)
  var payload = PayloadPath(dir)
  var stages: list<dict<any>> = [
    {action: 'prepare', label: 'prepare staging', tools: []},
  ]

  if kind ==# 'pip'
    var package = PackageName(spec, install) .. PipVersionSuffix(install)
    stages->add({command: ['python3', '-m', 'pip', 'install',
      '--disable-pip-version-check', '--no-input', '--target', payload, package],
      label: 'pip install'})
  elseif kind ==# 'go'
    stages->add({command: ['go', 'install', GoPackageName(spec, install)],
      env: {
        GOBIN: payload .. '/bin',
        GOPATH: work .. '/gopath',
        GO111MODULE: 'on',
      },
      label: 'go install'})
  elseif kind ==# 'npm'
    var npm_package = PackageName(spec, install) .. NpmVersionSuffix(install)
    stages->add({command: ['npm', 'install', '--no-audit', '--no-fund',
      '--prefix', payload, npm_package], label: 'npm install'})
  elseif kind ==# 'git'
    var git_url = AsString(get(install, 'url', ''))
    if git_url == ''
      return {stages: [], error: 'gadget ' .. name .. ' has no install.url'}
    endif
    stages->add({command: ['git', 'clone', git_url, payload], label: 'clone'})
    var ref = AsString(get(install, 'ref', ''))
    if ref != ''
      stages->add({command: ['git', '-C', payload, 'checkout', '--detach', ref], label: 'checkout pinned ref'})
    endif
    stages->add({command: ['git', '-C', payload, 'submodule', 'sync', '--recursive'], label: 'sync submodules'})
    stages->add({command: ['git', '-C', payload, 'submodule', 'update', '--init', '--recursive'], label: 'initialise submodules'})
    AddBuildStages(stages, install, work, payload, dir)
  elseif kind ==# 'archive'
    var archive = AsString(get(options, 'archive', ''))
    if archive == ''
      archive = AsString(get(install, 'archive', ''))
    endif
    var archive_path = archive == '' ? '' : fnamemodify(archive, ':p')
    var file_name = AsString(get(install, 'file_name', ''))
    var target = AsString(get(install, 'target', file_name))
    var url = SubstituteInstallTokens(AsString(get(install, 'url', '')), install)
    if target == ''
      target = url == '' ? 'download' : DownloadName(url)
    endif
    var downloaded = work .. '/' .. DOWNLOAD_DIR .. '/' .. target
    if archive_path == ''
      if url == ''
        return {stages: [], error: 'gadget ' .. name .. ' needs an archive path or install.url'}
      endif
      archive_path = downloaded
      stages->add({command: ['curl', '-fsSL', '-o', archive_path, url], label: 'download'})
    endif

    var checksum = AsString(get(install, 'checksum', ''))
    if checksum != ''
      stages->add({action: 'verify-sha256', path: archive_path, checksum: checksum,
        label: 'verify sha256', tools: ['sha256sum']})
    endif

    var format = InferFormat(archive_path == '' ? downloaded : archive_path,
      AsString(get(install, 'format', '')))
    var extract_input = archive_path
    if format ==# 'zip.gz'
      extract_input = work .. '/' .. DOWNLOAD_DIR .. '/' .. target .. '.unpacked.vsix'
      stages->add({command: ['sh', '-c', 'gzip -dc "$1" > "$2"', 'sh',
        archive_path, extract_input], label: 'decompress zip.gz'})
      format = 'zip'
    endif
    stages->add(ExtractStage(extract_input, payload))

    var executable_items = AsList(get(install, 'executable',
      get(install, 'make_executable', [])))
    if !empty(executable_items)
      stages->add({action: 'chmod', paths: executable_items, label: 'set executable bits'})
    endif
    for preserved in AsList(get(install, 'preserve', []))
      var text = AsString(preserved)
      if text != ''
        stages->add({command: ['sh', '-c',
          'if [ -e "$1" ]; then mkdir -p "$(dirname "$2")"; cp -a "$1" "$2"; fi',
          'sh', dir .. '/' .. text, payload .. '/' .. text],
          label: 'preserve ' .. text})
      endif
    endfor
  endif

  AddVerifyAndPublish(stages, install)
  return {
    stages: stages,
    error: '',
    staged: true,
    dir: dir,
    work: work,
    payload: payload,
    platform: AsString(get(install, 'platform', '')),
    version: AsString(get(install, 'version', '')),
  }
enddef

# --------------------------------------------------------------- actions

def RemoveTree(path: string): string
  if path == '' || path ==# '/' || path ==# expand('~')
    return 'refusing to remove unsafe path: ' .. path
  endif
  if isdirectory(path) || filereadable(path)
    if delete(path, 'rf') != 0
      return 'cannot remove ' .. path
    endif
  endif
  return ''
enddef

def ActionPrepare(rec: dict<any>): string
  var work = AsString(get(rec, 'work', ''))
  var payload = AsString(get(rec, 'payload', ''))
  if work == '' || payload == ''
    return 'staging paths are missing'
  endif
  var err = RemoveTree(work)
  if err != ''
    return err
  endif
  try
    mkdir(fnamemodify(rec.dir, ':h'), 'p')
    mkdir(payload, 'p')
    mkdir(work .. '/' .. DOWNLOAD_DIR, 'p')
  catch
    return 'cannot create staging area: ' .. v:exception
  endtry
  return ''
enddef

def ActionVerifySha256(stage: dict<any>): string
  var path = AsString(get(stage, 'path', ''))
  var expected = tolower(AsString(get(stage, 'checksum', '')))
  if path == '' || !filereadable(path)
    return 'archive not found for checksum verification: ' .. path
  endif
  var output = systemlist('sha256sum ' .. shellescape(path))
  if v:shell_error != 0 || empty(output)
    return 'sha256sum failed for ' .. path
  endif
  var actual = tolower(split(output[0])[0])
  if actual !=# expected
    return 'checksum mismatch for ' .. path .. ': got ' .. actual
      .. ', expected ' .. expected
  endif
  return ''
enddef

def ActionChmod(rec: dict<any>, stage: dict<any>): string
  var payload = AsString(get(rec, 'payload', ''))
  for item in AsList(get(stage, 'paths', []))
    var relative = AsString(item)
    if relative == ''
      continue
    endif
    var path = payload .. '/' .. relative
    if filereadable(path) || isdirectory(path)
      try
        setfperm(path, 'rwxr-xr-x')
      catch
        return 'cannot mark executable: ' .. path .. ': ' .. v:exception
      endtry
    endif
  endfor
  return ''
enddef

def ActionCheckEntry(rec: dict<any>, stage: dict<any>): string
  var payload = AsString(get(rec, 'payload', ''))
  for item in AsList(get(stage, 'entries', []))
    var relative = AsString(item)
    if relative == ''
      continue
    endif
    var path = payload .. '/' .. relative
    if !filereadable(path) && !isdirectory(path)
      return 'adapter entry is missing after install: ' .. relative
    endif
  endfor
  return ''
enddef

def ActionPublish(rec: dict<any>): string
  var dir = AsString(get(rec, 'dir', ''))
  var work = AsString(get(rec, 'work', ''))
  var payload = AsString(get(rec, 'payload', ''))
  var backup = BackupPath(dir)
  if dir == '' || payload == '' || !isdirectory(payload)
    return 'staging payload is missing'
  endif
  var err = RemoveTree(backup)
  if err != ''
    return err
  endif

  var had_old = isdirectory(dir) || filereadable(dir)
  if had_old && rename(dir, backup) != 0
    return 'cannot move existing installation aside: ' .. dir
  endif
  if rename(payload, dir) != 0
    if had_old
      silent! rename(backup, dir)
    endif
    return 'cannot publish staged installation to ' .. dir
  endif
  if had_old
    RemoveTree(backup)
  endif
  RemoveTree(work)
  return ''
enddef

def RunAction(rec: dict<any>, stage: dict<any>): string
  var action = AsString(get(stage, 'action', ''))
  if action ==# 'prepare'
    return ActionPrepare(rec)
  endif
  if action ==# 'verify-sha256'
    return ActionVerifySha256(stage)
  endif
  if action ==# 'chmod'
    return ActionChmod(rec, stage)
  endif
  if action ==# 'check-entry'
    return ActionCheckEntry(rec, stage)
  endif
  if action ==# 'publish'
    return ActionPublish(rec)
  endif
  return 'unknown installer action: ' .. action
enddef

# ------------------------------------------------------------------ jobs

def FindByChannel(channel: any): dict<any>
  for rec in s_jobs
    if get(rec, 'has_job', false)
      try
        if string(job_getchannel(rec.job)) ==# string(channel)
          return rec
        endif
      catch
      endtry
    endif
  endfor
  return {}
enddef

def FindByJob(job: any): dict<any>
  for rec in s_jobs
    if get(rec, 'has_job', false)
      try
        if job_info(rec.job).process == job_info(job).process
          return rec
        endif
      catch
      endtry
    endif
  endfor
  return {}
enddef

def RecordSummary(rec: dict<any>): dict<any>
  var stages: list<string> = []
  for stage in get(rec, 'stages', [])
    if has_key(stage, 'action')
      stages->add(AsString(get(stage, 'label', get(stage, 'action', 'action'))))
    else
      stages->add(join(AsList(get(stage, 'command', [])), ' '))
    endif
  endfor
  return {
    name: get(rec, 'name', ''),
    status: get(rec, 'status', ''),
    error: get(rec, 'error', ''),
    dir: get(rec, 'dir', ''),
    stages: stages,
    stage_index: get(rec, 'index', 0),
    stage_count: len(stages),
    current: join(AsList(get(rec, 'stage', [])), ' '),
    output: copy(get(rec, 'output', [])),
    archive: get(rec, 'archive', ''),
    force: get(rec, 'force', false),
    started: get(rec, 'started', ''),
    finished: get(rec, 'finished', ''),
  }
enddef

def WriteMarker(rec: dict<any>): void
  var spec = vim9debug#gadgets#Get(rec.name)
  var raw_install: dict<any> = get(spec, 'install', {})
  var install = PlatformInstall(raw_install)
  var payload: dict<any> = {
    name: rec.name,
    adapter: AsString(get(spec, 'adapter', rec.name)),
    version: AsString(get(install, 'version', '')),
    kind: AsString(get(install, 'kind', 'manual')),
    dir: rec.dir,
    platform: AsString(get(install, 'platform', vim9debug#installer#HostPlatform())),
    installed_at: strftime('%Y-%m-%dT%H:%M:%S', localtime()),
  }
  if has_key(install, 'file_name')
    payload.file_name = AsString(install.file_name)
  endif
  if has_key(install, 'checksum')
    payload.checksum = AsString(install.checksum)
  endif
  if has_key(install, 'ref')
    payload.ref = AsString(install.ref)
  endif
  try
    mkdir(rec.dir, 'p')
    writefile([json_encode(payload)], rec.dir .. '/' .. MARKER)
    rec.marker = rec.dir .. '/' .. MARKER
  catch
    rec.error = 'failed to write install marker: ' .. v:exception
    Message(rec.error, true)
  endtry
enddef

def Finish(rec: dict<any>, status: string, error: string = ''): void
  rec.status = status
  if error != ''
    rec.error = error
  endif
  rec.finished = strftime('%Y-%m-%dT%H:%M:%S', localtime())
  if status ==# 'error' && get(rec, 'staged', false)
    RemoveTree(AsString(get(rec, 'work', '')))
  endif
  if status ==# 'ok'
    Message('installed ' .. rec.name .. ' in ' .. rec.dir)
  else
    Message('install failed for ' .. rec.name .. ': ' .. get(rec, 'error', ''), true)
  endif
enddef

def Advance(rec: dict<any>): void
  while rec.index < len(rec.stages)
    var candidate: dict<any> = rec.stages[rec.index]
    if !has_key(candidate, 'action')
      StartJob(rec)
      return
    endif
    var action_error = RunAction(rec, candidate)
    if action_error != ''
      Finish(rec, 'error', action_error)
      return
    endif
    rec.index += 1
  endwhile
  WriteMarker(rec)
  if rec.status !=# 'error'
    Finish(rec, 'ok')
  endif
enddef

def StartJob(rec: dict<any>): void
  if rec.index >= len(rec.stages)
    Advance(rec)
    return
  endif
  var stage: dict<any> = rec.stages[rec.index]
  var command = AsList(get(stage, 'command', []))
  if empty(command)
    Finish(rec, 'error', 'empty install command')
    return
  endif
  rec.stage = command
  var options: dict<any> = {
    out_cb: function('vim9debug#installer#OnJobOut'),
    err_cb: function('vim9debug#installer#OnJobErr'),
    exit_cb: function('vim9debug#installer#OnJobExit'),
  }
  var cwd = AsString(get(stage, 'cwd', ''))
  if cwd != ''
    options.cwd = cwd
  endif
  var env = get(stage, 'env', {})
  if type(env) == v:t_dict && !empty(env)
    options.env = env
  endif
  var job: any = 0
  try
    job = job_start(command, options)
  catch
    Finish(rec, 'error', 'failed to start ' .. join(command, ' ') .. ': ' .. v:exception)
    return
  endtry
  if job_status(job) ==# 'fail'
    Finish(rec, 'error', 'failed to start ' .. join(command, ' ') .. ' (status ' .. job_status(job) .. ')')
    return
  endif
  rec.job = job
  rec.has_job = true
  try
    rec.process = job_info(job).process
  catch
    rec.process = -1
  endtry
enddef

def NewRecord(name: string, dir: string, plan: dict<any>, options: dict<any>): dict<any>
  if get(plan, 'staged', false)
    mkdir(fnamemodify(dir, ':h'), 'p')
  else
    mkdir(dir, 'p')
  endif
  var rec: dict<any> = {
    name: name,
    dir: dir,
    work: AsString(get(plan, 'work', WorkPath(dir))),
    payload: AsString(get(plan, 'payload', PayloadPath(dir))),
    staged: get(plan, 'staged', false),
    stages: deepcopy(plan.stages),
    index: 0,
    job: 0,
    has_job: false,
    process: -1,
    status: 'running',
    error: '',
    output: [],
    stage: [],
    archive: AsString(get(options, 'archive', '')),
    force: get(options, 'force', false),
    started: strftime('%Y-%m-%dT%H:%M:%S', localtime()),
    finished: '',
  }
  return rec
enddef

legacy def vim9debug#installer#OnJobOut(channel: any, msg: string): void
  var rec = FindByChannel(channel)
  if !empty(rec)
    var lines = AsList(split(msg, "\n"))
    for line in lines
      if line != ''
        rec.output->add(line)
      endif
    endfor
  endif
enddef

legacy def vim9debug#installer#OnJobErr(channel: any, msg: string): void
  var rec = FindByChannel(channel)
  if !empty(rec)
    var lines = AsList(split(msg, "\n"))
    for line in lines
      if line != ''
        rec.output->add(line)
      endif
    endfor
  endif
enddef

legacy def vim9debug#installer#OnJobExit(job: any, status: number): void
  var rec = FindByJob(job)
  if empty(rec)
    return
  endif
  if status != 0
    Finish(rec, 'error', 'install command failed (status ' .. status .. '): '
      .. join(AsList(get(rec, 'stage', [])), ' '))
    return
  endif
  rec.index += 1
  Advance(rec)
enddef

# --------------------------------------------------------- dependency check

def CommandOfStage(stage: any): list<any>
  if type(stage) == v:t_dict
    return AsList(get(stage, 'command', []))
  endif
  if type(stage) == v:t_list
    return AsList(stage)
  endif
  return []
enddef

# Return the unique command[0] values that cannot be executed.  The input may
# be a Plan() result, a stage list, or a list of command lists; accepting those
# shapes keeps the low-level helper useful to both tests and custom installers.
legacy def vim9debug#installer#MissingTools(source: any): list<string>
  var stages: list<any> = []
  if type(source) == v:t_dict
    stages = AsList(get(source, 'stages', []))
  elseif type(source) == v:t_list
    stages = source
  endif
  var missing: list<string> = []
  for stage in stages
    if type(stage) == v:t_dict
      for action_tool in AsList(get(stage, 'tools', []))
        var required = AsString(action_tool)
        if required != '' && executable(required) == 0 && index(missing, required) < 0
          missing->add(required)
        endif
      endfor
    endif
    var command = CommandOfStage(stage)
    if empty(command)
      continue
    endif
    var tool = AsString(command[0])
    if tool == ''
      continue
    endif
    if executable(tool) == 0 && index(missing, tool) < 0
      missing->add(tool)
    endif
  endfor
  return missing
enddef

# Check a gadget name, a Plan() result, or a stage list before any job starts.
# A dependency failure is synchronous and uses the documented mason-like
# "missing dependencies" error instead of failing later inside job_start().
legacy def vim9debug#installer#Check(target: any, options: dict<any> = {}): dict<any>
  var plan: dict<any> = {stages: [], error: 'invalid installer check target'}
  if type(target) == v:t_string
    plan = vim9debug#installer#Plan(target, options)
  elseif type(target) == v:t_dict
    plan = target
  elseif type(target) == v:t_list
    plan = {stages: target, error: ''}
  endif
  var stages = AsList(get(plan, 'stages', []))
  var missing = vim9debug#installer#MissingTools(stages)
  var error = AsString(get(plan, 'error', ''))
  if error == '' && !empty(missing)
    error = 'missing dependencies: ' .. join(missing, ', ')
  endif
  return {ok: error == '', error: error, missing: missing, stages: stages}
enddef

# ------------------------------------------------------------------- API

legacy def vim9debug#installer#Install(name: string, options: dict<any> = {}): dict<any>
  var spec = vim9debug#gadgets#Get(name)
  if empty(spec)
    return {name: name, status: 'error', error: 'unknown gadget: ' .. name, output: []}
  endif
  var force = get(options, 'force', false) || get(options, 'update', false)
  if !force && vim9debug#installer#Installed(name)
    return {
      name: name,
      status: 'installed',
      error: '',
      dir: vim9debug#gadgets#Dir(name),
      output: [],
      marker: MarkerPath(name),
    }
  endif
  for existing in s_jobs
    if get(existing, 'name', '') ==# name && get(existing, 'status', '') ==# 'running'
      return RecordSummary(existing)
    endif
  endfor
  var plan = vim9debug#installer#Plan(name, options)
  if get(plan, 'error', '') != ''
    return {name: name, status: 'error', error: plan.error, output: [],
      dir: vim9debug#gadgets#Dir(name)}
  endif
  var rec = NewRecord(name, vim9debug#gadgets#Dir(name), plan, options)
  s_jobs->add(rec)
  var check = vim9debug#installer#Check(plan)
  if !get(check, 'ok', false)
    Finish(rec, 'error', AsString(get(check, 'error', 'missing dependencies')))
    return RecordSummary(rec)
  endif
  Advance(rec)
  return RecordSummary(rec)
enddef

legacy def vim9debug#installer#InstallArchive(name: string, archive: string, options: dict<any> = {}): dict<any>
  var merged = deepcopy(options)
  merged.archive = archive
  merged.force = true
  return vim9debug#installer#Install(name, merged)
enddef

legacy def vim9debug#installer#Update(name: string): dict<any>
  return vim9debug#installer#Install(name, {force: true, update: true})
enddef

legacy def vim9debug#installer#UpdateAll(): list<dict<any>>
  var results: list<dict<any>> = []
  for name in vim9debug#gadgets#Names()
    if vim9debug#installer#Installed(name)
      results->add(vim9debug#installer#Update(name))
    endif
  endfor
  return results
enddef

legacy def vim9debug#installer#InstallAll(): list<dict<any>>
  var results: list<dict<any>> = []
  for name in vim9debug#gadgets#BuiltinNames()
    results->add(vim9debug#installer#Install(name, {}))
  endfor
  return results
enddef

legacy def vim9debug#installer#Jobs(): list<dict<any>>
  var summaries: list<dict<any>> = []
  for rec in s_jobs
    summaries->add(RecordSummary(rec))
  endfor
  return summaries
enddef

legacy def vim9debug#installer#LastJob(): dict<any>
  return empty(s_jobs) ? {} : RecordSummary(s_jobs[-1])
enddef

legacy def vim9debug#installer#Running(): number
  var count = 0
  for rec in s_jobs
    if get(rec, 'status', '') ==# 'running'
      count += 1
    endif
  endfor
  return count
enddef

# Block until all install jobs finished (tests and :Vim9DebugInstall use it).
legacy def vim9debug#installer#Wait(timeout_ms: number = 10000): bool
  var start = reltime()
  while vim9debug#installer#Running() > 0
    sleep 10m
    if reltimefloat(reltime(start)) * 1000.0 >= timeout_ms
      return false
    endif
  endwhile
  return true
enddef

legacy def vim9debug#installer#Status(name: string): dict<any>
  var info = vim9debug#installer#Info(name)
  var state = info.installed ? 'installed' : 'missing'
  var latest: dict<any> = {}
  for rec in s_jobs
    if get(rec, 'name', '') ==# name
      latest = RecordSummary(rec)
    endif
  endfor
  if !empty(latest) && latest.status ==# 'running'
    state = 'installing'
  elseif !empty(latest) && latest.status ==# 'error'
    state = 'error'
  endif
  info.state = state
  info.job = latest
  return info
enddef

legacy def vim9debug#installer#Command(name: string, variant: string = ''): list<string>
  return vim9debug#gadgets#Command(name, variant)
enddef

legacy def vim9debug#installer#Reset(): void
  s_jobs = []
enddef

legacy def vim9debug#installer#Register(spec: any): bool
  var errors = vim9debug#gadgets#Validate(spec)
  if !empty(errors)
    Message('cannot register gadget: ' .. join(errors, '; '), true)
    return false
  endif
  var existing: any = exists('g:vim9debug_custom_gadgets') ? g:vim9debug_custom_gadgets : []
  if type(existing) != v:t_list
    existing = []
  endif
  var entry = deepcopy(spec)
  var replaced = false
  for index in range(len(existing))
    if type(existing[index]) == v:t_dict && get(existing[index], 'name', '') ==# entry.name
      existing[index] = entry
      replaced = true
      break
    endif
  endfor
  if !replaced
    existing->add(entry)
  endif
  g:vim9debug_custom_gadgets = existing
  vim9debug#gadgets#Reload()
  return true
enddef

legacy def vim9debug#installer#Complete(lead: string, cmdline: string = '', cursorpos: number = 0): list<string>
  var matches: list<string> = []
  for name in vim9debug#gadgets#Names()
    if lead == '' || name->stridx(lead) == 0
      matches->add(name)
    endif
  endfor
  return matches
enddef

# --------------------------------------------------------------- commands

legacy def vim9debug#installer#CommandInstall(args: string = ''): void
  var words = split(args)
  if empty(words)
    Message('usage: :Vim9DebugInstall {gadget} [archive]')
    return
  endif
  var name = words[0]
  var archive = len(words) > 1 ? words[1] : ''
  var result = archive == ''
    ? vim9debug#installer#Install(name, {})
    : vim9debug#installer#InstallArchive(name, fnamemodify(archive, ':p'))
  if get(result, 'status', '') ==# 'error'
    Message('cannot install ' .. name .. ': ' .. get(result, 'error', ''), true)
  elseif get(result, 'status', '') ==# 'installed'
    Message(name .. ' is already installed')
  elseif get(result, 'status', '') ==# 'running'
    Message('installing ' .. name .. ' (job started)')
  endif
enddef

legacy def vim9debug#installer#CommandUpdate(args: string = ''): void
  var names = split(args)
  if empty(names)
    for result in vim9debug#installer#UpdateAll()
      Message('updating ' .. get(result, 'name', '') .. ': ' .. get(result, 'status', ''))
    endfor
    return
  endif
  for name in names
    var result = vim9debug#installer#Update(name)
    Message('updating ' .. name .. ': ' .. get(result, 'status', '')
      .. (get(result, 'error', '') == '' ? '' : ' (' .. result.error .. ')'))
  endfor
enddef

# The plugin file is not part of this delivery, so the installer registers its
# own commands the first time it is loaded.  The guard keeps a future plugin
# registration authoritative.
if exists(':Vim9DebugInstall') != 2
  command! -nargs=* -complete=customlist,vim9debug#installer#Complete
    \ Vim9DebugInstall
    \ call vim9debug#installer#CommandInstall(<q-args>)
endif

if exists(':Vim9DebugUpdate') != 2
  command! -nargs=* -complete=customlist,vim9debug#installer#Complete
    \ Vim9DebugUpdate
    \ call vim9debug#installer#CommandUpdate(<q-args>)
endif
