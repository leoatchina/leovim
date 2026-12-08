vim9script
# vim9debug: launch templates and ${...} expansion engine.
#
# Built-in templates are the `.vim9debug.json` / `.vimspector.json` skeletons
# for the thirteen built-in gadget families.  A template is a plain Dictionary:
#
#   {id, gadget, language, label, configuration: {...}, parameters: {...}}
#
# Build() turns one template into a complete configuration file (with
# `version`, `default`, `configurations`, `parameters`) and expands every
# variable against the current editor context.
#
# Supported expansion syntax (same surface as the original plugin):
#
#   ${name}            value of `name` (context key, env:VAR, computed)
#   ${name:default}    value of `name`, or `default` when it is unknown
#                      (the default may itself contain ${...})
#   $$                 a literal dollar sign
#   *${name}           list splice: when `name` is a List, its elements are
#                      inserted into the surrounding list (used for
#                      "args": ["*${args}"])
#
# Computed variables: workspaceRoot, workspaceFolder, cwd, file, absoluteFile,
# relativeFile, fileDirname, fileBasename, fileBasenameNoExtension,
# fileExtname, userHome, home, gadgetRoot, pathSeparator, configFile,
# configDir, hostname, timestamp.  Unknown variables are left verbatim and
# reported by LastUnresolved(); ExpandStrict() turns them into an error.

const TEMPLATE_ORDER: list<string> = [
  'python',
  'c',
  'cpp',
  'rust',
  'go',
  'javascript',
  'typescript',
  'bash',
  'java',
  'tcl',
  'csharp',
  'fsharp',
  'vbnet',
  'php',
  'firefox',
  'chrome',
  'lua',
]

const COMPUTED: list<string> = [
  'workspaceRoot',
  'workspaceFolder',
  'cwd',
  'file',
  'absoluteFile',
  'relativeFile',
  'fileDirname',
  'fileBasename',
  'fileBasenameNoExtension',
  'fileExtname',
  'userHome',
  'home',
  'gadgetRoot',
  'gadgetDir',
  'pathSeparator',
  'configFile',
  'configDir',
  'hostname',
  'timestamp',
]

const TEMPLATES: dict<any> = {
  python: {
    id: 'python',
    gadget: 'debugpy',
    language: 'python',
    label: 'Python: Launch current file',
    configuration: {
      adapter: 'debugpy',
      request: 'launch',
      configuration: {
        program: '${file}',
        args: ['*${args}'],
        cwd: '${workspaceRoot}',
        console: 'integratedTerminal',
        stopOnEntry: false,
        justMyCode: true,
      },
    },
    parameters: {args: []},
  },

  c: {
    id: 'c',
    gadget: 'vscode-cpptools',
    language: 'c',
    label: 'C: Launch current file (gdb)',
    configuration: {
      adapter: 'cppdbg',
      request: 'launch',
      configuration: {
        program: '${file}',
        args: ['*${args}'],
        cwd: '${workspaceRoot}',
        stopAtEntry: false,
        externalConsole: false,
        MIMode: 'gdb',
      },
    },
    parameters: {args: []},
  },

  cpp: {
    id: 'cpp',
    gadget: 'vscode-cpptools',
    language: 'cpp',
    label: 'C++: Launch current file (gdb)',
    configuration: {
      adapter: 'cppdbg',
      request: 'launch',
      configuration: {
        program: '${file}',
        args: ['*${args}'],
        cwd: '${workspaceRoot}',
        stopAtEntry: false,
        externalConsole: false,
        MIMode: 'gdb',
      },
    },
    parameters: {args: []},
  },

  rust: {
    id: 'rust',
    gadget: 'CodeLLDB',
    language: 'rust',
    label: 'Rust: Launch target/debug binary',
    configuration: {
      adapter: 'lldb',
      request: 'launch',
      configuration: {
        program: '${workspaceRoot}/target/debug/${fileBasenameNoExtension}',
        args: ['*${args}'],
        cwd: '${workspaceRoot}',
        stopOnEntry: false,
      },
    },
    parameters: {args: []},
  },

  go: {
    id: 'go',
    gadget: 'delve',
    language: 'go',
    label: 'Go: Launch current package',
    configuration: {
      adapter: 'go',
      request: 'launch',
      configuration: {
        mode: 'debug',
        program: '${workspaceRoot}',
        args: ['*${args}'],
        cwd: '${workspaceRoot}',
        stopOnEntry: false,
      },
    },
    parameters: {args: []},
  },

  javascript: {
    id: 'javascript',
    gadget: 'vscode-js-debug',
    language: 'javascript',
    label: 'JavaScript: Launch current file (node)',
    configuration: {
      adapter: 'vscode-js-debug',
      request: 'launch',
      configuration: {
        type: 'pwa-node',
        program: '${file}',
        args: ['*${args}'],
        cwd: '${workspaceRoot}',
        console: 'integratedTerminal',
        stopOnEntry: false,
      },
    },
    parameters: {args: []},
  },

  typescript: {
    id: 'typescript',
    gadget: 'vscode-js-debug',
    language: 'typescript',
    label: 'TypeScript: Launch current file (node)',
    configuration: {
      adapter: 'vscode-js-debug',
      request: 'launch',
      configuration: {
        type: 'pwa-node',
        program: '${file}',
        args: ['*${args}'],
        cwd: '${workspaceRoot}',
        console: 'integratedTerminal',
        stopOnEntry: false,
      },
    },
    parameters: {args: []},
  },

  bash: {
    id: 'bash',
    gadget: 'vscode-bash-debug',
    language: 'bash',
    label: 'Bash: Launch current script',
    configuration: {
      adapter: 'vscode-bash',
      request: 'launch',
      configuration: {
        type: 'bashdb',
        program: '${file}',
        args: ['*${args}'],
        argsString: '',
        env: {},
        pathBash: 'bash',
        pathBashdb: '${gadgetDir}/extension/bashdb_dir/bashdb',
        pathBashdbLib: '${gadgetDir}/extension/bashdb_dir',
        pathCat: 'cat',
        pathMkfifo: 'mkfifo',
        pathPkill: 'pkill',
        cwd: '${workspaceRoot}',
        terminalKind: 'integrated',
      },
    },
    parameters: {args: []},
  },

  java: {
    id: 'java',
    gadget: 'vscode-java-debug',
    language: 'java',
    label: 'Java: Launch application',
    configuration: {
      adapter: 'vscode-java',
      request: 'launch',
      configuration: {
        mainClass: '${mainClass}',
        sourcePaths: ['${workspaceRoot}/src/main/java'],
        classPaths: ['${workspaceRoot}/target/classes'],
        project: '${projectName}',
        args: '*${argsString}',
        stopOnEntry: true,
        console: 'integratedTerminal',
        stepFilters: {skipClasses: ['$$JDK']},
      },
    },
    parameters: {
      DAPPort: 5005,
      mainClass: 'com.example.Main',
      projectName: '',
      argsString: '',
    },
  },

  tcl: {
    id: 'tcl',
    gadget: 'tclpro',
    language: 'tcl',
    label: 'Tcl: Run current script',
    configuration: {
      adapter: 'tclpro',
      request: 'launch',
      configuration: {
        target: '${file}',
        args: ['*${args}'],
        tclsh: 'tclsh',
        cwd: '${workspaceRoot}',
        extensionDirs: [
          '${workspaceRoot}/.tclpro/extensions',
          '${userHome}/.tclpro/extensions',
        ],
      },
    },
    parameters: {args: []},
  },

  csharp: {
    id: 'csharp',
    gadget: 'netcoredbg',
    language: 'csharp',
    label: 'C#: Launch application',
    configuration: {
      adapter: 'netcoredbg',
      request: 'launch',
      configuration: {
        program: '${workspaceRoot}/bin/Debug/netcoreapp6.0/${fileBasenameNoExtension}.dll',
        args: ['*${args}'],
        cwd: '${workspaceRoot}',
        stopAtEntry: false,
      },
    },
    parameters: {args: []},
  },

  fsharp: {
    id: 'fsharp',
    gadget: 'netcoredbg',
    language: 'fsharp',
    label: 'F#: Launch application',
    configuration: {
      adapter: 'netcoredbg',
      request: 'launch',
      configuration: {
        program: '${workspaceRoot}/bin/Debug/netcoreapp6.0/${fileBasenameNoExtension}.dll',
        args: ['*${args}'],
        cwd: '${workspaceRoot}',
        stopAtEntry: false,
      },
    },
    parameters: {args: []},
  },

  vbnet: {
    id: 'vbnet',
    gadget: 'netcoredbg',
    language: 'vbnet',
    label: 'VB.NET: Launch application',
    configuration: {
      adapter: 'netcoredbg',
      request: 'launch',
      configuration: {
        program: '${workspaceRoot}/bin/Debug/netcoreapp6.0/${fileBasenameNoExtension}.dll',
        args: ['*${args}'],
        cwd: '${workspaceRoot}',
        stopAtEntry: false,
      },
    },
    parameters: {args: []},
  },

  php: {
    id: 'php',
    gadget: 'vscode-php-debug',
    language: 'php',
    label: 'PHP: Run current script',
    configuration: {
      adapter: 'vscode-php-debug',
      request: 'launch',
      configuration: {
        program: '${file}',
        args: ['*${args}'],
        stopOnEntry: false,
        externalConsole: true,
      },
    },
    parameters: {args: []},
  },

  firefox: {
    id: 'firefox',
    gadget: 'vscode-firefox-debug',
    language: 'firefox',
    label: 'Firefox: Launch local web application',
    configuration: {
      adapter: 'firefox',
      request: 'launch',
      configuration: {
        url: '${url}',
        webRoot: '${workspaceRoot}/www',
        reAttach: true,
      },
    },
    parameters: {url: 'http://localhost:1234/'},
  },

  chrome: {
    id: 'chrome',
    gadget: 'debugger-for-chrome',
    language: 'chrome',
    label: 'Chrome: Launch local web application',
    configuration: {
      adapter: 'chrome',
      request: 'launch',
      configuration: {
        url: '${url}',
        webRoot: '${workspaceRoot}/www',
      },
    },
    parameters: {url: 'http://localhost:1234/'},
  },

  lua: {
    id: 'lua',
    gadget: 'local-lua-debugger-vscode',
    language: 'lua',
    label: 'Lua: Debug current file',
    configuration: {
      adapter: 'lua-local',
      request: 'launch',
      configuration: {
        type: 'lua-local',
        cwd: '${workspaceFolder}',
        program: {
          lua: 'lua',
          file: '${file}',
          stopOnEntry: false,
        },
      },
    },
    parameters: {},
  },
}

var s_unresolved: list<string> = []

def AsString(value: any, fallback: string = ''): string
  return type(value) == v:t_string ? value : fallback
enddef

# ---------------------------------------------------------------- utilities

# Split an argument string using the POSIX shell-like quoting rules of the
# original implementation's shlex.split(): whitespace separates words,
# single/double quotes group text and are removed, and backslash escapes the
# next character outside quotes.  Inside double quotes backslash only escapes
# a quote, backslash, dollar sign or backtick.
legacy def vim9debug#templates#SplitArgs(text: string): list<string>
  var args: list<string> = []
  var current = ''
  var active = false
  var quote = ''
  var escaped = false
  var index = 0
  var length = strchars(text)
  while index < length
    var char = strcharpart(text, index, 1)
    if escaped
      current ..= char
      active = true
      escaped = false
    elseif quote ==# "'"
      if char ==# "'"
        quote = ''
      else
        current ..= char
      endif
      active = true
    elseif quote ==# '"'
      if char ==# '"'
        quote = ''
      elseif char ==# '\'
        var next_char = index + 1 < length ? strcharpart(text, index + 1, 1) : ''
        if next_char ==# '"' || next_char ==# '\' || next_char ==# '$' || next_char ==# '`'
          current ..= next_char
          index += 1
        else
          current ..= char
        endif
      else
        current ..= char
      endif
      active = true
    elseif char =~# '\s'
      if active
        args->add(current)
        current = ''
        active = false
      endif
    elseif char ==# "'" || char ==# '"'
      quote = char
      active = true
    elseif char ==# '\'
      escaped = true
      active = true
    else
      current ..= char
      active = true
    endif
    index += 1
  endwhile
  if escaped
    throw 'vim9debug: unterminated escape in arguments'
  endif
  if quote != ''
    throw 'vim9debug: unterminated quote in arguments'
  endif
  if active
    args->add(current)
  endif
  return args
enddef

legacy def vim9debug#templates#Merge(base: any, extra: any): any
  if type(base) != v:t_dict || type(extra) != v:t_dict
    return type(extra) == v:t_none ? deepcopy(base) : deepcopy(extra)
  endif
  var merged: dict<any> = deepcopy(base)
  for [key, value] in items(extra)
    if has_key(merged, key) && type(merged[key]) == v:t_dict && type(value) == v:t_dict
      merged[key] = vim9debug#templates#Merge(merged[key], value)
    else
      merged[key] = deepcopy(value)
    endif
  endfor
  return merged
enddef

legacy def vim9debug#templates#Computed(): list<string>
  return copy(COMPUTED)
enddef

legacy def vim9debug#templates#LastUnresolved(): list<string>
  return copy(s_unresolved)
enddef

def WorkRoot(): string
  var root = exists('g:vim9debug_workspace_root') ? g:vim9debug_workspace_root : ''
  if type(root) != v:t_string || root == ''
    return getcwd()
  endif
  return root
enddef

legacy def vim9debug#templates#Context(overrides: dict<any> = {}): dict<any>
  var file = expand('%:p')
  var file_dir = file == '' ? getcwd() : fnamemodify(file, ':h')
  var ctx: dict<any> = {
    workspaceRoot: WorkRoot(),
    workspaceFolder: WorkRoot(),
    cwd: getcwd(),
    file: file,
    absoluteFile: file,
    relativeFile: file == '' ? '' : fnamemodify(file, ':~:.'),
    fileDirname: file_dir,
    fileBasename: file == '' ? '' : fnamemodify(file, ':t'),
    fileBasenameNoExtension: file == '' ? '' : fnamemodify(file, ':t:r'),
    fileExtname: file == '' ? '' : fnamemodify(file, ':e'),
    userHome: expand('~'),
    home: expand('~'),
    gadgetRoot: vim9debug#gadgets#GadgetRoot(),
    gadgetDir: vim9debug#gadgets#GadgetRoot(),
    pathSeparator: has('win32') ? '\' : '/',
    configFile: '',
    configDir: '',
    hostname: hostname(),
    timestamp: strftime('%Y%m%d-%H%M%S'),
  }
  for [key, value] in items(overrides)
    ctx[key] = deepcopy(value)
  endfor
  return ctx
enddef

# --------------------------------------------------------------- templates

legacy def vim9debug#templates#List(): list<string>
  return copy(TEMPLATE_ORDER)
enddef

legacy def vim9debug#templates#Catalog(): list<dict<any>>
  var catalog: list<dict<any>> = []
  for id in TEMPLATE_ORDER
    var template = deepcopy(TEMPLATES[id])
    catalog->add({
      id: template.id,
      gadget: template.gadget,
      language: template.language,
      label: template.label,
    })
  endfor
  return catalog
enddef

legacy def vim9debug#templates#Get(id: string): dict<any>
  return has_key(TEMPLATES, id) ? deepcopy(TEMPLATES[id]) : {}
enddef

legacy def vim9debug#templates#For(gadget: string): list<string>
  var ids: list<string> = []
  var variant_templates: list<string> = []
  var spec = vim9debug#gadgets#Get(gadget)
  for [variant_name, variant_spec] in items(get(spec, 'variants', {}))
    if type(variant_spec) == v:t_dict
      var raw_templates: any = get(variant_spec, 'templates', [])
      if type(raw_templates) == v:t_list
        for template_id in raw_templates
          variant_templates->add(template_id)
        endfor
      endif
    endif
  endfor
  for id in TEMPLATE_ORDER
    if AsString(get(TEMPLATES[id], 'gadget', '')) ==# gadget
        || index(variant_templates, id) >= 0
      ids->add(id)
    endif
  endfor
  return ids
enddef

# Build a complete configuration document from a template and expand it.
legacy def vim9debug#templates#Build(id: string, overrides: dict<any> = {}): dict<any>
  var template = vim9debug#templates#Get(id)
  if empty(template)
    return {}
  endif
  var parameters: dict<any> = vim9debug#templates#Merge(
    get(template, 'parameters', {}),
    get(overrides, 'parameters', {}))
  var configuration: dict<any> = vim9debug#templates#Merge(
    get(get(template, 'configuration', {}), 'configuration', {}),
    get(overrides, 'configuration', {}))
  var label = AsString(get(overrides, 'label', template.label), template.label)
  var adapter = AsString(get(overrides, 'adapter',
    get(get(template, 'configuration', {}), 'adapter', '')), '')
  var request = AsString(get(overrides, 'request',
    get(get(template, 'configuration', {}), 'request', 'launch')), 'launch')

  var document: dict<any> = {
    version: 1,
    default: label,
    configurations: {},
    parameters: parameters,
  }
  document.configurations[label] = {
    adapter: adapter,
    request: request,
    configuration: configuration,
    parameters: parameters,
  }

  var context_data: dict<any> = deepcopy(parameters)
  var extra_context = get(overrides, 'context', {})
  if type(extra_context) == v:t_dict
    context_data = vim9debug#templates#Merge(context_data, extra_context)
  endif
  if !has_key(context_data, 'gadgetDir')
    context_data.gadgetDir = vim9debug#gadgets#Dir(AsString(get(template, 'gadget', '')))
  endif
  var context = vim9debug#templates#Context(context_data)
  return vim9debug#templates#Expand(document, context)
enddef

# ------------------------------------------------------------- expansion

def FindClose(text: string, open_index: number): number
  var depth = 0
  var index = open_index
  var length = strlen(text)
  while index < length
    var char = text[index]
    if char == '{'
      depth += 1
    elseif char == '}'
      depth -= 1
      if depth == 0
        return index
      endif
    endif
    index += 1
  endwhile
  return -1
enddef

# Split "name:default" at the first top-level colon.
def SplitDefault(expr: string): list<any>
  var depth = 0
  var index = 0
  var length = strlen(expr)
  while index < length
    var char = expr[index]
    if char == '{'
      depth += 1
    elseif char == '}'
      depth -= 1
    elseif char == ':' && depth == 0
      return [strpart(expr, 0, index), true, strpart(expr, index + 1)]
    endif
    index += 1
  endwhile
  return [expr, false, '']
enddef

# Returns [found, value] for a single variable name (no default syntax).
def Lookup(name: string, context: dict<any>): list<any>
  if has_key(context, name)
    return [true, context[name]]
  endif
  if strpart(name, 0, 4) ==# 'env:'
    var var_name = strpart(name, 4)
    if var_name == ''
      return [false, '']
    endif
    if exists('$' .. var_name)
      return [true, getenv(var_name)]
    endif
    return [false, '']
  endif
  return [false, '']
enddef

def RecordUnresolved(name: string): void
  if index(s_unresolved, name) < 0
    s_unresolved->add(name)
  endif
enddef

def Stringify(value: any): string
  var kind = type(value)
  if kind == v:t_string
    return value
  elseif kind == v:t_bool
    return value ? 'true' : 'false'
  elseif kind == v:t_none
    return ''
  elseif kind == v:t_list
    var parts: list<string> = []
    for item in value
      parts->add(Stringify(item))
    endfor
    return join(parts, ' ')
  elseif kind == v:t_dict
    return json_encode(value)
  endif
  return string(value)
enddef

def SplatName(item: string): string
  if strpart(item, 0, 3) !=# '*${'
    return ''
  endif
  var close = FindClose(item, 2)
  if close != strlen(item) - 1
    return ''
  endif
  return strpart(item, 3, close - 3)
enddef

def ExpandText(text: string, context: dict<any>): string
  var result = ''
  var index = 0
  var length = strlen(text)
  while index < length
    var char = text[index]
    if char == '$' && index + 1 < length
      var next_char = text[index + 1]
      if next_char == '$'
        result ..= '$'
        index += 2
        continue
      elseif next_char == '{'
        var close = FindClose(text, index + 1)
        if close > 0
          var expr = strpart(text, index + 2, close - index - 2)
          var parts: list<any> = strpart(expr, 0, 4) ==# 'env:'
            ? [expr, false, '']
            : SplitDefault(expr)
          var name = parts[0]
          var found = Lookup(name, context)
          if found[0]
            result ..= Stringify(found[1])
          elseif parts[1]
            result ..= ExpandText(parts[2], context)
          else
            RecordUnresolved(name)
            result ..= strpart(text, index, close - index + 1)
          endif
          index = close + 1
          continue
        endif
      endif
    endif
    result ..= char
    index += 1
  endwhile
  return result
enddef

def ExpandValue(value: any, context: dict<any>): any
  var kind = type(value)
  if kind == v:t_string
    return ExpandText(value, context)
  elseif kind == v:t_list
    var expanded: list<any> = []
    for item in value
      if type(item) == v:t_string
        var splat = SplatName(item)
        if splat != ''
          var found = Lookup(splat, context)
          if found[0]
            if type(found[1]) == v:t_list
              for element in found[1]
                expanded->add(ExpandValue(element, context))
              endfor
            else
              var scalar_text = Stringify(ExpandValue(found[1], context))
              for argument in vim9debug#templates#SplitArgs(scalar_text)
                expanded->add(argument)
              endfor
            endif
          else
            RecordUnresolved(splat)
            expanded->add(ExpandText(item, context))
          endif
          continue
        endif
      endif
      expanded->add(ExpandValue(item, context))
    endfor
    return expanded
  elseif kind == v:t_dict
    var expanded: dict<any> = {}
    for [key, item] in items(value)
      expanded[key] = ExpandValue(item, context)
    endfor
    return expanded
  endif
  return value
enddef

legacy def vim9debug#templates#ExpandString(text: string, context: dict<any> = {}): string
  s_unresolved = []
  var ctx = vim9debug#templates#Context(context)
  return ExpandText(text, ctx)
enddef

legacy def vim9debug#templates#Expand(value: any, context: dict<any> = {}): any
  s_unresolved = []
  var ctx = vim9debug#templates#Context(context)
  return ExpandValue(value, ctx)
enddef

# Same as Expand(), but unresolved variables become an error instead of being
# kept verbatim (used to validate user configuration files).
legacy def vim9debug#templates#ExpandStrict(value: any, context: dict<any> = {}): any
  var expanded = vim9debug#templates#Expand(value, context)
  var missing = vim9debug#templates#LastUnresolved()
  if !empty(missing)
    throw 'vim9debug: unresolved variable(s): ' .. join(missing, ', ')
  endif
  return expanded
enddef
