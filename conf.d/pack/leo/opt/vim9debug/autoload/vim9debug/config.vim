vim9script
# vim9debug: configuration files and template generation.
#
# Two on-disk formats are understood, with the same shape (the original
# `.vimspector.json` shape is a compatible superset):
#
#   {
#     "version": 1,
#     "default": "Python: Launch current file",
#     "adapters": { "debugpy": { "command": [...], "transport": "stdio" } },
#     "parameters": { "args": [] },
#     "configurations": {
#       "Name": {
#         "adapter": "debugpy",
#         "request": "launch",
#         "configuration": { "program": "${file}", "args": ["*${args}"] },
#         "parameters": { "args": [] }
#       }
#     }
#   }
#
# Lookup order: ./.vim9debug.json, then ./.vimspector.json, walking up towards
# the filesystem root.  `adapters` entries take precedence over the gadget
# registry, so a user can point at an already installed adapter without
# touching the built-in gadgets.
#
# Resolve() produces exactly what vim9debug#session#Start() expects:
#   {adapter, request, transport, command, cwd, env, launch, ...}
# with every ${...} variable expanded against the template context (parameters
# included, so "args": ["*${args}"] works).

const FILE_NAMES: list<string> = ['.vim9debug.json', '.vimspector.json']
const DOCUMENT_KEYS: list<string> = ['version', 'default', 'adapters',
  'configurations', 'parameters']

var s_last: dict<any> = {}

def AsString(value: any, fallback: string = ''): string
  return type(value) == v:t_string ? value : fallback
enddef

def AsDict(value: any): dict<any>
  return type(value) == v:t_dict ? value : {}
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

legacy def vim9debug#config#FileNames(): list<string>
  return copy(FILE_NAMES)
enddef

legacy def vim9debug#config#Format(path: string): string
  var base = fnamemodify(path, ':t')
  if base ==# '.vimspector.json' || base =~# 'vimspector'
    return 'vimspector'
  endif
  return 'vim9debug'
enddef

# ---------------------------------------------------------------- discovery

legacy def vim9debug#config#Candidates(start: string = ''): list<string>
  var dir = start == '' ? expand('%:p:h') : expand(start)
  if dir == ''
    dir = getcwd()
  endif
  dir = fnamemodify(dir, ':p')
  if dir !~# '/$'
    dir ..= '/'
  endif
  var found: list<string> = []
  while true
    for name in FILE_NAMES
      var candidate = dir .. name
      if filereadable(candidate)
        found->add(candidate)
      endif
    endfor
    var stripped = substitute(dir, '/\+$', '', '')
    var parent = fnamemodify(stripped, ':h')
    if parent ==# stripped || parent ==# '' || stripped ==# ''
      break
    endif
    dir = parent .. '/'
  endwhile
  return found
enddef

legacy def vim9debug#config#Find(start: string = ''): string
  var candidates = vim9debug#config#Candidates(start)
  return empty(candidates) ? '' : candidates[0]
enddef

# ----------------------------------------------------------------- parsing

legacy def vim9debug#config#Parse(text: string): dict<any>
  if text =~# '^\s*$'
    return {ok: false, error: 'empty configuration file', data: {}}
  endif
  var data: any = {}
  try
    data = json_decode(text)
  catch
    return {ok: false, error: 'invalid JSON: ' .. v:exception, data: {}}
  endtry
  if type(data) != v:t_dict
    return {ok: false, error: 'top-level JSON value must be an object', data: {}}
  endif
  return {ok: true, error: '', data: data}
enddef

def NormalizeEntry(name: string, raw: any, errors: list<string>): dict<any>
  if type(raw) != v:t_dict
    errors->add('configuration ' .. name .. ': expected an object')
    return {}
  endif
  var entry = deepcopy(raw)
  var configuration: dict<any> = {}
  if has_key(entry, 'configuration')
    configuration = AsDict(get(entry, 'configuration', {}))
    if type(get(entry, 'configuration', {})) != v:t_dict
      errors->add('configuration ' .. name .. ': "configuration" must be an object')
    endif
  else
    # Shorthand: the entry itself holds the launch arguments.
    configuration = deepcopy(entry)
    for key in ['name', 'adapter', 'request', 'parameters', 'label']
      if has_key(configuration, key)
        unlet configuration[key]
      endif
    endfor
  endif
  var parameters = AsDict(get(entry, 'parameters', {}))
  if type(get(entry, 'parameters', {})) != v:t_dict
    errors->add('configuration ' .. name .. ': "parameters" must be an object')
  endif
  var request = AsString(get(entry, 'request', get(configuration, 'request', 'launch')))
  if request == ''
    request = 'launch'
  endif
  return {
    name: name,
    adapter: AsString(get(entry, 'adapter', '')),
    request: request,
    configuration: configuration,
    parameters: parameters,
  }
enddef

def Normalize(raw: dict<any>, path: string, format: string): dict<any>
  var errors: list<string> = []
  var cfg: dict<any> = {
    ok: true,
    path: path,
    format: format,
    version: get(raw, 'version', 1),
    default: AsString(get(raw, 'default', '')),
    configurations: {},
    adapters: {},
    parameters: AsDict(get(raw, 'parameters', {})),
    errors: errors,
  }

  var configurations: any = get(raw, 'configurations', {})
  if type(configurations) == v:t_dict
    for [name, entry] in items(configurations)
      var normalized = NormalizeEntry(name, entry, errors)
      if !empty(normalized)
        cfg.configurations[name] = normalized
      endif
    endfor
  elseif type(configurations) == v:t_list
    var index = 0
    for entry in configurations
      var name = ''
      if type(entry) == v:t_dict
        name = AsString(get(entry, 'name', ''))
      endif
      if name == ''
        name = 'Configuration ' .. index
      endif
      var normalized = NormalizeEntry(name, entry, errors)
      if !empty(normalized)
        cfg.configurations[name] = normalized
      endif
      index += 1
    endfor
  else
    errors->add('"configurations" must be an object or a list')
  endif

  var adapters: any = get(raw, 'adapters', {})
  if type(adapters) == v:t_dict
    for [name, adapter] in items(adapters)
      if type(adapter) == v:t_dict
        cfg.adapters[name] = deepcopy(adapter)
      else
        errors->add('adapter ' .. name .. ': expected an object')
      endif
    endfor
  elseif !empty(adapters)
    errors->add('"adapters" must be an object')
  endif

  if type(cfg.parameters) != v:t_dict
    cfg.parameters = {}
  endif

  if empty(cfg.configurations)
    errors->add('no configurations found')
  endif
  return cfg
enddef

legacy def vim9debug#config#Load(path: string = ''): dict<any>
  var target = path == '' ? vim9debug#config#Find() : expand(path)
  if target == ''
    return {ok: false, error: 'no configuration file found', path: '',
      format: '', configurations: {}, adapters: {}, parameters: {}, errors: []}
  endif
  if !filereadable(target)
    return {ok: false, error: 'configuration file not readable: ' .. target,
      path: target, format: vim9debug#config#Format(target),
      configurations: {}, adapters: {}, parameters: {}, errors: []}
  endif
  var lines: list<string> = []
  try
    lines = readfile(target)
  catch
    return {ok: false, error: 'cannot read ' .. target .. ': ' .. v:exception,
      path: target, format: vim9debug#config#Format(target),
      configurations: {}, adapters: {}, parameters: {}, errors: []}
  endtry
  var parsed = vim9debug#config#Parse(join(lines, "\n"))
  if !parsed.ok
    return {ok: false, error: parsed.error .. ' (' .. target .. ')',
      path: target, format: vim9debug#config#Format(target),
      configurations: {}, adapters: {}, parameters: {}, errors: []}
  endif
  var cfg = Normalize(parsed.data, target, vim9debug#config#Format(target))
  cfg.ok = empty(cfg.errors)
  if !cfg.ok
    cfg.error = join(cfg.errors, '; ')
  endif
  s_last = cfg
  return cfg
enddef

legacy def vim9debug#config#Last(): dict<any>
  return deepcopy(s_last)
enddef

legacy def vim9debug#config#Names(cfg: dict<any>): list<string>
  return keys(AsDict(get(cfg, 'configurations', {})))
enddef

legacy def vim9debug#config#Default(cfg: dict<any>): string
  var names = vim9debug#config#Names(cfg)
  var preferred = AsString(get(cfg, 'default', ''))
  if preferred != '' && index(names, preferred) >= 0
    return preferred
  endif
  return empty(names) ? '' : names[0]
enddef

legacy def vim9debug#config#Get(cfg: dict<any>, name: string = ''): dict<any>
  var target = name == '' ? vim9debug#config#Default(cfg) : name
  var configurations = AsDict(get(cfg, 'configurations', {}))
  return has_key(configurations, target) ? deepcopy(configurations[target]) : {}
enddef

# Merged parameter dictionaries, later sources win.
legacy def vim9debug#config#Parameters(cfg: dict<any>, name: string = '', overrides: dict<any> = {}): dict<any>
  var entry = vim9debug#config#Get(cfg, name)
  var result = vim9debug#templates#Merge(
    AsDict(get(cfg, 'parameters', {})),
    AsDict(get(entry, 'parameters', {})))
  return vim9debug#templates#Merge(result, AsDict(overrides))
enddef

# ----------------------------------------------------------------- resolve

def TcpPortInUse(port: number): bool
  try
    var probe = ch_open('127.0.0.1:' .. port, {
      mode: 'raw',
      waittime: 50,
      timeout: 50,
    })
    if ch_status(probe) ==# 'open'
      silent! ch_close(probe)
      return true
    endif
  catch
  endtry
  return false
enddef

# Pick an ephemeral port that is not already accepting localhost TCP
# connections.  The adapter still owns the final bind, so this is a best-effort
# race-free-enough replacement for vimspector's ${unusedLocalPort} helper.
def NewLocalPort(): number
  var seed = rand()
  for attempt in range(40)
    var candidate = 20000 + (seed + attempt * 379) % 20000
    if !TcpPortInUse(candidate)
      return candidate
    endif
  endfor
  return 20000 + rand() % 20000
enddef

def ReplaceRuntimePort(value: any, port: number): any
  if type(value) == v:t_string
    var result = substitute(value, '\${port}', string(port), 'g')
    result = substitute(result, '\${unusedLocalPort}', string(port), 'g')
    return result
  endif
  if type(value) == v:t_list
    var replaced_list: list<any> = []
    for item in value
      replaced_list->add(ReplaceRuntimePort(item, port))
    endfor
    return replaced_list
  endif
  if type(value) == v:t_dict
    var replaced_dict: dict<any> = {}
    for [key, item] in items(value)
      replaced_dict[key] = ReplaceRuntimePort(item, port)
    endfor
    return replaced_dict
  endif
  return value
enddef

legacy def vim9debug#config#Resolve(source: any, name: string = '', overrides: dict<any> = {}): dict<any>
  var cfg: dict<any> = {}
  if type(source) == v:t_dict
    cfg = source
  elseif type(source) == v:t_string
    cfg = vim9debug#config#Load(source)
  else
    cfg = vim9debug#config#Load()
  endif
  if !get(cfg, 'ok', false)
    return {ok: false, error: get(cfg, 'error', 'invalid configuration'),
      unresolved: [], errors: []}
  endif

  var label = name == '' ? vim9debug#config#Default(cfg) : name
  if label == ''
    return {ok: false, error: 'no configuration selected', unresolved: [], errors: []}
  endif
  var entry = vim9debug#config#Get(cfg, label)
  if empty(entry)
    return {ok: false, error: 'configuration not found: ' .. label,
      unresolved: [], errors: []}
  endif

  var adapter_id = AsString(get(overrides, 'adapter', get(entry, 'adapter', '')))
  var adapter_def: dict<any> = {}
  if has_key(AsDict(get(cfg, 'adapters', {})), adapter_id)
    adapter_def = AsDict(cfg.adapters[adapter_id])
  endif
  var found: dict<any> = {}
  if adapter_id != '' && empty(adapter_def)
    found = vim9debug#gadgets#ByAdapter(adapter_id)
  endif
  if empty(found) && adapter_id != '' && !empty(vim9debug#gadgets#Get(adapter_id))
    found = {gadget: adapter_id, variant: '', spec: vim9debug#gadgets#Get(adapter_id)}
  endif
  var gadget_spec: dict<any> = AsDict(get(found, 'spec', {}))
  if adapter_id == ''
    return {ok: false, error: 'configuration ' .. label .. ' has no adapter',
      unresolved: [], errors: []}
  endif

  var parameters = vim9debug#config#Parameters(cfg, label, get(overrides, 'parameters', {}))

  var context: dict<any> = deepcopy(parameters)
  var config_path = AsString(get(cfg, 'path', ''))
  var config_dir = config_path == '' ? '' : fnamemodify(config_path, ':h')
  if exists('g:vim9debug_workspace_root') && type(get(g:, 'vim9debug_workspace_root', '')) == v:t_string
    var root: string = get(g:, 'vim9debug_workspace_root', '')
    if root != ''
      context.workspaceRoot = root
      context.workspaceFolder = root
    endif
  elseif config_dir != ''
    context.workspaceRoot = config_dir
    context.workspaceFolder = config_dir
  endif
  if config_path != ''
    context.configFile = config_path
    context.configDir = config_dir
  endif
  if !empty(found)
    context.gadgetDir = vim9debug#gadgets#Dir(found.gadget)
  endif

  var launch_src = vim9debug#templates#Merge(
    AsDict(get(gadget_spec, 'launch', {})),
    AsDict(get(entry, 'configuration', {})))
  launch_src = vim9debug#templates#Merge(launch_src,
    AsDict(get(overrides, 'configuration', {})))

  var command_src: list<string> = []
  if has_key(adapter_def, 'command')
    for part in AsList(adapter_def.command)
      command_src->add(AsString(part))
    endfor
  elseif !empty(found)
    command_src = vim9debug#gadgets#Command(found.gadget, get(found, 'variant', ''))
  endif

  var env_src = AsDict(get(adapter_def, 'env', get(gadget_spec, 'env', {})))
  var cwd_src = AsString(get(adapter_def, 'cwd', ''))
  var bundle: dict<any> = {
    launch: launch_src,
    command: command_src,
    env: env_src,
    cwd: cwd_src,
    host: get(adapter_def, 'host', get(gadget_spec, 'host', '')),
    port: get(adapter_def, 'port', get(gadget_spec, 'port', '')),
  }
  var expanded: dict<any> = vim9debug#templates#Expand(bundle, context)

  var transport = AsString(get(adapter_def, 'transport',
    get(gadget_spec, 'transport', 'stdio')))
  if transport == ''
    transport = 'stdio'
  endif
  if transport ==# 'tcp'
    var port_text = AsString(get(expanded, 'port', ''))
    if port_text == '' || port_text =~# '\${' || str2nr(port_text) <= 0
      var allocated = NewLocalPort()
      expanded = ReplaceRuntimePort(expanded, allocated)
      expanded.port = allocated
    endif
  endif
  var request = AsString(get(entry, 'request',
    get(overrides, 'request', get(expanded.launch, 'request', 'launch'))))
  if request == ''
    request = 'launch'
  endif
  var launch_args = AsDict(get(expanded, 'launch', {}))
  if has_key(launch_args, 'request')
    unlet launch_args.request
  endif
  var cwd_value = AsString(get(expanded, 'cwd', ''))
  if cwd_value == ''
    cwd_value = AsString(get(launch_args, 'cwd', ''))
  endif

  var unresolved_items: list<string> = []
  for unresolved_name in vim9debug#templates#LastUnresolved()
    if transport ==# 'tcp' && index(['port', 'unusedLocalPort', 'host', 'listenOn'], unresolved_name) >= 0
      continue
    endif
    unresolved_items->add(unresolved_name)
  endfor

  var resolved: dict<any> = {
    ok: true,
    name: label,
    label: label,
    adapter: adapter_id,
    request: request,
    transport: transport,
    command: AsList(expanded.command),
    cwd: cwd_value,
    env: AsDict(expanded.env),
    host: AsString(get(expanded, 'host', '')),
    port: get(expanded, 'port', ''),
    launch: launch_args,
    configuration: deepcopy(launch_args),
    parameters: parameters,
    path: config_path,
    format: AsString(get(cfg, 'format', '')),
    gadget: AsString(get(found, 'gadget', '')),
    variant: AsString(get(found, 'variant', '')),
    unresolved: unresolved_items,
    errors: [],
  }
  return resolved
enddef

# Resolve and hand the result to the DAP session layer.
legacy def vim9debug#config#Start(source: any = '', name: string = '', overrides: dict<any> = {}): dict<any>
  var resolved = vim9debug#config#Resolve(source, name, overrides)
  if !get(resolved, 'ok', false)
    vim9debug#ui#Message(get(resolved, 'error', 'cannot resolve configuration'), true)
    return resolved
  endif
  if !exists('*vim9debug#session#Start')
    vim9debug#ui#Message('starting a session requires the DAP layer', true)
    return resolved
  endif
  resolved.session = vim9debug#session#Start(resolved)
  return resolved
enddef

# ---------------------------------------------------------------- encoding

def EncodeValue(value: any, indent: string, pretty: bool): string
  var kind = type(value)
  if kind == v:t_dict
    if empty(value)
      return '{}'
    endif
    var pad = pretty ? indent .. '  ' : ''
    var items: list<string> = []
    for key in keys(value)
      var separator = pretty ? ': ' : ':'
      items->add(pad .. json_encode(key) .. separator
        .. EncodeValue(value[key], pad, pretty))
    endfor
    return pretty
      ? "{\n" .. join(items, ",\n") .. "\n" .. indent .. "}"
      : '{' .. join(items, ',') .. '}'
  elseif kind == v:t_list
    if empty(value)
      return '[]'
    endif
    var pad = pretty ? indent .. '  ' : ''
    var items: list<string> = []
    for item in value
      items->add(pad .. EncodeValue(item, pad, pretty))
    endfor
    return pretty
      ? "[\n" .. join(items, ",\n") .. "\n" .. indent .. "]"
      : '[' .. join(items, ',') .. ']'
  elseif kind == v:t_bool
    return value ? 'true' : 'false'
  elseif kind == v:t_none
    return 'null'
  elseif kind == v:t_string
    return json_encode(value)
  endif
  return json_encode(value)
enddef

legacy def vim9debug#config#Encode(value: any, pretty: bool = true): string
  return EncodeValue(value, '', pretty)
enddef

def Clean(cfg: dict<any>): dict<any>
  var document: dict<any> = {}
  for key in DOCUMENT_KEYS
    if has_key(cfg, key)
      document[key] = deepcopy(cfg[key])
    endif
  endfor
  if empty(document)
    return deepcopy(cfg)
  endif
  return document
enddef

legacy def vim9debug#config#Write(path: string, cfg: dict<any>): dict<any>
  var target = expand(path)
  if target == ''
    return {ok: false, error: 'no output path given'}
  endif
  var document = Clean(cfg)
  try
    var dir = fnamemodify(target, ':h')
    if dir != '' && !isdirectory(dir)
      mkdir(dir, 'p')
    endif
    writefile(split(vim9debug#config#Encode(document), "\n"), target)
  catch
    return {ok: false, error: 'cannot write ' .. target .. ': ' .. v:exception,
      path: target}
  endtry
  return {ok: true, path: target, format: vim9debug#config#Format(target),
    error: ''}
enddef

# Generate a configuration file from a built-in template.
legacy def vim9debug#config#Generate(template_id: string, path: string = '', overrides: dict<any> = {}): dict<any>
  var template = vim9debug#templates#Get(template_id)
  if empty(template)
    return {ok: false, error: 'unknown template: ' .. template_id,
      path: ''}
  endif
  var target = path
  if target == ''
    var configured: string = get(g:, 'vim9debug_config_file', '')
    target = configured != '' ? configured : getcwd() .. '/.vim9debug.json'
  endif
  target = expand(target)
  if filereadable(target) && !get(overrides, 'force', false)
    return {ok: false, error: 'file exists: ' .. target, path: target,
      template: template_id}
  endif
  var build_overrides = deepcopy(overrides)
  if !has_key(build_overrides, 'context')
    var target_dir = fnamemodify(target, ':h')
    build_overrides.context = {workspaceRoot: target_dir, workspaceFolder: target_dir}
  endif
  var document = vim9debug#templates#Build(template_id, build_overrides)
  if empty(document)
    return {ok: false, error: 'cannot build template ' .. template_id,
      path: target, template: template_id}
  endif
  var written = vim9debug#config#Write(target, document)
  written.template = template_id
  written.config = document
  return written
enddef

# Generate the same document under the original `.vimspector.json` name.
legacy def vim9debug#config#GenerateVimspector(template_id: string, path: string = '', overrides: dict<any> = {}): dict<any>
  var target = path == '' ? getcwd() .. '/.vimspector.json' : path
  return vim9debug#config#Generate(template_id, target, overrides)
enddef

# Generate one configuration file per built-in template into a directory.
legacy def vim9debug#config#GenerateAll(dir: string, overrides: dict<any> = {}): list<dict<any>>
  var results: list<dict<any>> = []
  for id in vim9debug#templates#List()
    var target = dir .. '/' .. id .. '.vim9debug.json'
    var merged = deepcopy(overrides)
    merged.force = true
    results->add(vim9debug#config#Generate(id, target, merged))
  endfor
  return results
enddef

legacy def vim9debug#config#Validate(source: any): list<string>
  var cfg: dict<any> = {}
  if type(source) == v:t_dict
    cfg = source
  elseif type(source) == v:t_string
    cfg = vim9debug#config#Load(source)
  else
    cfg = vim9debug#config#Load()
  endif
  if !get(cfg, 'ok', false)
    return [get(cfg, 'error', 'invalid configuration')]
  endif
  var errors: list<string> = copy(get(cfg, 'errors', []))
  if empty(vim9debug#config#Names(cfg))
    errors->add('no configurations found')
  endif
  for name in vim9debug#config#Names(cfg)
    var entry = vim9debug#config#Get(cfg, name)
    var adapter_id = AsString(get(entry, 'adapter', ''))
    if adapter_id == ''
      errors->add('configuration ' .. name .. ' has no adapter')
      continue
    endif
    var known = !empty(vim9debug#gadgets#ByAdapter(adapter_id))
      || has_key(AsDict(get(cfg, 'adapters', {})), adapter_id)
    if !known
      errors->add('configuration ' .. name .. ': unknown adapter ' .. adapter_id)
    endif
  endfor
  return errors
enddef

legacy def vim9debug#config#Complete(lead: string, cmdline: string = '', cursorpos: number = 0): list<string>
  var cfg = vim9debug#config#Load()
  var matches: list<string> = []
  for name in vim9debug#config#Names(cfg)
    if lead == '' || name->stridx(lead) == 0
      matches->add(name)
    endif
  endfor
  return matches
enddef
