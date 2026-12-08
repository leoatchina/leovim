vim9script
# vim9debug: gadget registry.
#
# A "gadget" describes one debug adapter family: how to install it, which
# command starts the adapter, which DAP transport it speaks and which built-in
# launch templates belong to it.  The registry mirrors the thirteen gadget
# entries shipped by the local Vimspector reference while preserving the
# original five vim9debug entries in their established order.
#
# Registry rules:
#   * the original five built-ins keep their relative order; the eight
#     remaining reference gadgets are appended in the approved order;
#   * a custom gadget with the same name overrides the built-in one in place;
#   * a custom gadget with a new name is appended;
#   * invalid custom entries are skipped and reported by Errors().
#
# Paths inside `command` may use ${gadgetRoot} (also accepted as
# ${gadget_root}) and ${gadgetDir}; Command() expands them.  TCP server
# commands may additionally use ${port} and ${host}; those are bound when the
# session starts the managed adapter process.

const BUILTIN_ORDER: list<string> = [
  'debugpy',
  'vscode-cpptools',
  'CodeLLDB',
  'delve',
  'vscode-js-debug',
  'vscode-java-debug',
  'tclpro',
  'netcoredbg',
  'vscode-bash-debug',
  'vscode-php-debug',
  'vscode-firefox-debug',
  'debugger-for-chrome',
  'local-lua-debugger-vscode',
]

const REQUIRED_KEYS: list<string> = ['name', 'adapter', 'command']
const INSTALL_KINDS: list<string> = ['pip', 'go', 'npm', 'git', 'archive', 'manual']

const BUILTINS: dict<any> = {
  debugpy: {
    name: 'debugpy',
    label: 'Python (debugpy)',
    languages: ['python'],
    adapter: 'debugpy',
    transport: 'stdio',
    command: ['python3', '-m', 'debugpy.adapter'],
    env: {
      PYTHONPATH: '${gadgetDir}',
    },
    check: ['python3', '-c', 'import debugpy'],
    install: {
      kind: 'pip',
      package: 'debugpy',
      module: 'debugpy',
      version: '1.8.22',
      entry: 'debugpy/adapter/__main__.py',
    },
    templates: ['python'],
    launch: {
      program: '${file}',
      args: ['*${args}'],
      cwd: '${workspaceRoot}',
      console: 'integratedTerminal',
      stopOnEntry: false,
      justMyCode: true,
    },
    parameters: {args: []},
    docs: 'https://github.com/microsoft/debugpy',
  },

  'vscode-cpptools': {
    name: 'vscode-cpptools',
    label: 'C/C++ (vscode-cpptools)',
    languages: ['c', 'cpp', 'rust'],
    adapter: 'cppdbg',
    adapter_aliases: ['vscode-cpptools'],
    transport: 'stdio',
    command: ['${gadgetRoot}/extension/debugAdapters/bin/OpenDebugAD7'],
    check: ['${gadgetRoot}/extension/debugAdapters/bin/OpenDebugAD7', '--help'],
    install: {
      kind: 'archive',
      version: '1.32.2',
      url: 'https://github.com/Microsoft/vscode-cpptools/releases/download/v${version}/${file_name}',
      format: 'zip',
      entry: 'extension/debugAdapters/bin/OpenDebugAD7',
      executable: ['extension/debugAdapters/bin/OpenDebugAD7'],
      platforms: {
        linux: {
          file_name: 'cpptools-linux-x64.vsix',
          checksum: '2931836d7fd3d41868631123a8f98f4c0932363183115d40a389cc2211e91b2b',
        },
        linux_arm64: {
          file_name: 'cpptools-linux-arm64.vsix',
          checksum: 'e2097ab158160245765c914e8a955b0540c61b59dc9b8d538d2a059d15bbf26d',
        },
        linux_armv7: {
          file_name: 'cpptools-linux-arm32.vsix',
          checksum: '43d19e1c451137ceda0b5de589fc8144a9cce235ab7ad5822e68df1aa7d4bd54',
        },
        macos: {
          file_name: 'cpptools-macOS-x64.vsix',
          checksum: '9a1da88b45eac50a2720b2d4a6135503c45c3998a3614833cf0a0f6f9f27ef93',
        },
        macos_arm64: {
          file_name: 'cpptools-macOS-arm64.vsix',
          checksum: '10c92aed8d04a3adbd1b35baa432f55188a3caf2d4eaca7b6313da2a6d2f6bab',
        },
        windows: {
          file_name: 'cpptools-windows-x64.vsix',
          checksum: 'e6060d4fd4dd34f7e8519bbdeba6338636139562e6d5b534ca6fe22702d04ee7',
        },
        windows_arm64: {
          file_name: 'cpptools-windows-arm64.vsix',
          checksum: 'f546f5951cb4022b8a7df5c07a6f057158c00702748c0e20e8ef1a9c5e72f6f0',
        },
      },
    },
    templates: ['c', 'cpp'],
    launch: {
      program: '${file}',
      args: ['*${args}'],
      cwd: '${workspaceRoot}',
      stopAtEntry: false,
      externalConsole: false,
      MIMode: 'gdb',
    },
    parameters: {args: []},
    docs: 'https://github.com/microsoft/vscode-cpptools',
  },

  CodeLLDB: {
    name: 'CodeLLDB',
    label: 'Rust / C++ (CodeLLDB)',
    languages: ['rust', 'cpp'],
    adapter: 'lldb',
    adapter_aliases: ['CodeLLDB'],
    transport: 'stdio',
    command: ['${gadgetRoot}/extension/adapter/codelldb'],
    check: ['${gadgetRoot}/extension/adapter/codelldb', '--version'],
    install: {
      kind: 'archive',
      version: 'v1.12.3',
      url: 'https://github.com/vadimcn/vscode-lldb/releases/download/${version}/${file_name}',
      format: 'zip',
      entry: 'extension/adapter/codelldb',
      executable: [
        'extension/adapter/codelldb',
        'extension/bin/codelldb-launch',
        'extension/lldb/bin/lldb',
        'extension/lldb/bin/lldb-server',
        'extension/lldb/bin/lldb-argdumper',
      ],
      platforms: {
        linux: {
          file_name: 'codelldb-linux-x64.vsix',
          checksum: '1cd7f386598022b51a5b93b9ffa23e812b23f519cfe1833384ec4bef4bfd1be1',
        },
        linux_arm64: {
          file_name: 'codelldb-linux-arm64.vsix',
          checksum: '0887f67d440554617894266f80706b700907c36b95e6e49d23b95a0e05318101',
        },
        linux_armv7: {
          file_name: 'codelldb-linux-armhf.vsix',
          checksum: '20294f0ea876a73c662bb09b1814551a859dc77156564b62c75acf1088ecaf30',
        },
        macos: {
          file_name: 'codelldb-darwin-x64.vsix',
          checksum: 'e25cc716b94c62c07fec268ff2785d2b797245b160502baef8b9c970a0c4d8e8',
        },
        macos_arm64: {
          file_name: 'codelldb-darwin-arm64.vsix',
          checksum: '2f114a990e1b368dd1dbd33c80c0e719767af2d228391ec0df0571c957f9ac91',
        },
        windows: {
          file_name: 'codelldb-win32-x64.vsix',
          checksum: 'a916e509308dac817732f63ca604a8b93ed29cd16f38a2fa9f0b64ed58e8f51a',
        },
      },
    },
    templates: ['rust', 'cpp'],
    launch: {
      program: '${workspaceRoot}/target/debug/${fileBasenameNoExtension}',
      args: ['*${args}'],
      cwd: '${workspaceRoot}',
      stopOnEntry: false,
    },
    parameters: {args: []},
    docs: 'https://github.com/vadimcn/codelldb',
  },

  delve: {
    name: 'delve',
    label: 'Go (delve)',
    languages: ['go'],
    adapter: 'go',
    adapter_aliases: ['delve'],
    transport: 'tcp',
    host: '127.0.0.1',
    port: '${port}',
    command: ['dlv', 'dap', '--listen', '${host}:${port}'],
    check: ['${gadgetRoot}/bin/dlv', 'version'],
    install: {
      kind: 'go',
      package: 'github.com/go-delve/delve/cmd/dlv',
      version: '1.27.2',
      binary: 'dlv',
      entry: 'bin/dlv',
    },
    templates: ['go'],
    launch: {
      mode: 'debug',
      program: '${workspaceRoot}',
      args: ['*${args}'],
      cwd: '${workspaceRoot}',
      stopOnEntry: false,
    },
    parameters: {args: []},
    docs: 'https://github.com/go-delve/delve',
  },

  # JavaScript/TypeScript uses the pinned prebuilt js-debug DAP archive.  The
  # legacy bash variant remains available for old configurations; new Bash
  # templates use the independent vscode-bash-debug gadget below.
  'vscode-js-debug': {
    name: 'vscode-js-debug',
    label: 'JavaScript/TypeScript (vscode-js-debug)',
    languages: ['javascript', 'typescript'],
    adapter: 'vscode-js-debug',
    adapter_aliases: ['js-debug'],
    transport: 'tcp',
    host: '127.0.0.1',
    port: '${port}',
    command: [
      'node',
      '${gadgetRoot}/js-debug/src/dapDebugServer.js',
      '${port}',
      '127.0.0.1',
    ],
    check: ['node', '--version'],
    install: {
      kind: 'archive',
      version: 'v1.140.1',
      file_name: 'js-debug-dap-v1.140.1.tar.gz',
      checksum: 'c72fab31bcbfdce6ad1f42adfd28eff8d4681dd3b03b5e2e6f9e72e6f9927faf',
      url: 'https://github.com/microsoft/vscode-js-debug/releases/download/${version}/${file_name}',
      format: 'tar',
      entry: 'js-debug/src/dapDebugServer.js',
      preserve: ['node_modules'],
    },
    templates: ['javascript', 'typescript'],
    variants: {
      bash: {
        adapter: 'bash',
        transport: 'stdio',
        command: ['node', '${gadgetRoot}/node_modules/bash-debug-adapter/out/adapter.js'],
        check: ['node', '--version'],
        install: {kind: 'npm', package: 'bash-debug-adapter'},
        launch: {
          program: '${file}',
          args: ['*${args}'],
          cwd: '${workspaceRoot}',
          stopOnEntry: false,
        },
        templates: ['bash'],
      },
    },
    launch: {
      type: 'pwa-node',
      program: '${file}',
      args: ['*${args}'],
      cwd: '${workspaceRoot}',
      console: 'integratedTerminal',
      stopOnEntry: false,
    },
    parameters: {args: []},
    docs: 'https://github.com/microsoft/vscode-js-debug',
  },

  'vscode-java-debug': {
    name: 'vscode-java-debug',
    label: 'Java (vscode-java-debug)',
    languages: ['java'],
    adapter: 'vscode-java',
    transport: 'tcp',
    host: '127.0.0.1',
    port: '${DAPPort:5005}',
    command: [],
    check: [],
    install: {
      kind: 'archive',
      publisher: 'vscjava',
      extension: 'vscode-java-debug',
      version: '0.60.0',
      file_name: 'vscjava.vscode-java-debug-0.60.0.vsix',
      checksum: '083098175a01e3fede64809f1d134f01833a048c7fb2f15b4a109467b6a39117',
      url: 'https://marketplace.visualstudio.com/_apis/public/gallery/publishers/${publisher}/vsextensions/${extension}/${version}/vspackage',
      format: 'zip.gz',
      entry: 'extension/package.json',
    },
    templates: ['java'],
    launch: {
      cwd: '${workspaceRoot}',
      console: 'integratedTerminal',
      stopOnEntry: true,
    },
    parameters: {DAPPort: 5005},
    docs: 'https://github.com/microsoft/vscode-java-debug',
  },

  tclpro: {
    name: 'tclpro',
    label: 'Tcl (TclProDebug)',
    languages: ['tcl'],
    adapter: 'tclpro',
    transport: 'stdio',
    command: ['${gadgetRoot}/bin/debugadapter'],
    check: ['tclsh'],
    install: {
      kind: 'git',
      url: 'https://github.com/puremourning/TclProDebug',
      ref: 'd322dc8850d1fd6a67465137fb47e42a849c879a',
      build: [
        {command: ['sh', './configure'], cwd: '${payload}/lib/tclparser', label: 'configure tclparser'},
        {command: ['make'], cwd: '${payload}/lib/tclparser', label: 'build tclparser'},
      ],
      entry: 'bin/debugadapter',
    },
    templates: ['tcl'],
    launch: {
      target: '${file}',
      args: ['*${args}'],
      tclsh: 'tclsh',
      cwd: '${workspaceRoot}',
      extensionDirs: [
        '${workspaceRoot}/.tclpro/extensions',
        '${userHome}/.tclpro/extensions',
      ],
    },
    parameters: {args: []},
    docs: 'https://github.com/puremourning/TclProDebug',
  },

  netcoredbg: {
    name: 'netcoredbg',
    label: '.NET (netcoredbg)',
    languages: ['csharp', 'fsharp', 'vbnet'],
    adapter: 'netcoredbg',
    transport: 'stdio',
    command: ['${gadgetRoot}/netcoredbg/netcoredbg', '--interpreter=vscode'],
    check: ['${gadgetRoot}/netcoredbg/netcoredbg', '--version'],
    install: {
      kind: 'archive',
      version: '3.1.3-1062',
      url: 'https://github.com/Samsung/netcoredbg/releases/download/${version}/${file_name}',
      format: 'tar',
      entry: 'netcoredbg/netcoredbg',
      executable: ['netcoredbg/netcoredbg'],
      platforms: {
        linux: {
          file_name: 'netcoredbg-linux-amd64.tar.gz',
          checksum: '3814341c028c81ff7eea03ac316ad92e9ad7d705d2a00e3e3df269cdc241c763',
        },
        linux_arm64: {
          file_name: 'netcoredbg-linux-arm64.tar.gz',
          checksum: 'fc9efb691a53932a7fac4b9f67af68ad0c2a4cbe59cb2c1a3c44c64959df2ba4',
        },
        macos: {
          file_name: 'netcoredbg-osx-amd64.tar.gz',
          checksum: '49459b066836b6a452f418501d7ecab57bcd7e60d8464faac21ff70b496b8634',
        },
        windows: {
          file_name: 'netcoredbg-win64.zip',
          checksum: 'c67ae052e0bcb9ce37000f261e2d397a0d5b6615cafe30c868239a78598dfb37',
          format: 'zip',
        },
      },
    },
    templates: ['csharp', 'fsharp', 'vbnet'],
    launch: {
      cwd: '${workspaceRoot}',
      args: ['*${args}'],
      stopAtEntry: false,
    },
    parameters: {args: []},
    docs: 'https://github.com/Samsung/netcoredbg',
  },

  'vscode-bash-debug': {
    name: 'vscode-bash-debug',
    label: 'Bash (vscode-bash-debug)',
    languages: ['bash'],
    adapter: 'vscode-bash',
    transport: 'stdio',
    command: ['node', '${gadgetRoot}/extension/out/bashDebug.js'],
    check: ['node', '--version'],
    env: {
      BASHDB_HOME: '${gadgetDir}/extension/bashdb_dir',
    },
    install: {
      kind: 'archive',
      version: '0.3.9',
      release: 'untagged-438733f35feb8659d939',
      file_name: 'bash-debug-0.3.9.vsix',
      checksum: '7605265eb3de643f0817d9b1870eec0d36a7de5a0d50628edb59937f1515fabc',
      url: 'https://github.com/rogalmic/vscode-bash-debug/releases/download/${release}/${file_name}',
      format: 'zip',
      entry: 'extension/out/bashDebug.js',
      executable: ['extension/bashdb_dir/bashdb'],
    },
    templates: ['bash'],
    launch: {
      request: 'launch',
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
    parameters: {args: []},
    docs: 'https://github.com/rogalmic/vscode-bash-debug',
  },

  'vscode-php-debug': {
    name: 'vscode-php-debug',
    label: 'PHP (vscode-php-debug)',
    languages: ['php'],
    adapter: 'vscode-php-debug',
    transport: 'stdio',
    command: ['node', '${gadgetRoot}/extension/out/phpDebug.js'],
    check: ['node', '--version'],
    install: {
      kind: 'archive',
      version: 'v1.40.2',
      file_name: 'php-debug-1.40.2.vsix',
      checksum: '17631993fe800083a2fc89a6782c8bf58a79603ad201ddff60d9b59ba2345d5f',
      url: 'https://github.com/xdebug/vscode-php-debug/releases/download/${version}/${file_name}',
      format: 'zip',
      entry: 'extension/out/phpDebug.js',
    },
    templates: ['php'],
    launch: {
      program: '${file}',
      args: ['*${args}'],
      stopOnEntry: false,
      externalConsole: true,
    },
    parameters: {args: []},
    docs: 'https://github.com/xdebug/vscode-php-debug',
  },

  'vscode-firefox-debug': {
    name: 'vscode-firefox-debug',
    label: 'Firefox (vscode-firefox-debug)',
    languages: ['javascript', 'typescript', 'firefox'],
    adapter: 'firefox',
    transport: 'stdio',
    command: ['node', '${gadgetRoot}/extension/dist/adapter.bundle.js'],
    check: ['node', '--version'],
    install: {
      kind: 'archive',
      publisher: 'firefox-devtools',
      extension: 'vscode-firefox-debug',
      version: '2.9.8',
      file_name: 'firefox-devtools.vscode-firefox-debug-2.9.8.vsix',
      target: 'firefox-devtools.vscode-firefox-debug-2.9.8.vsix.gz',
      checksum: 'f36038b14e87e1a4dae29a1c31b462b630d793d95c0cf40ed350d0511e9e1606',
      url: 'https://marketplace.visualstudio.com/_apis/public/gallery/publishers/${publisher}/vsextensions/${extension}/${version}/vspackage',
      format: 'zip.gz',
      entry: 'extension/dist/adapter.bundle.js',
    },
    templates: ['firefox'],
    launch: {
      url: 'http://localhost:1234/',
      webRoot: '${workspaceRoot}/www',
      reAttach: true,
    },
    parameters: {},
    docs: 'https://github.com/firefox-devtools/vscode-firefox-debug',
  },

  'debugger-for-chrome': {
    name: 'debugger-for-chrome',
    label: 'Chrome (debugger-for-chrome)',
    languages: ['javascript', 'typescript', 'chrome'],
    adapter: 'chrome',
    transport: 'stdio',
    command: ['node', '${gadgetRoot}/extension/out/src/chromeDebug.js'],
    check: ['node', '--version'],
    install: {
      kind: 'archive',
      publisher: 'msjsdiag',
      extension: 'debugger-for-chrome',
      version: '4.13.0',
      file_name: 'msjsdiag.debugger-for-chrome-4.13.0.vsix',
      target: 'msjsdiag.debugger-for-chrome-4.13.0.vsix.gz',
      checksum: '7c6c7a84db2323f86d52b3683d5bfe4a206074a58f791d271845407859d49c5b',
      url: 'https://marketplace.visualstudio.com/_apis/public/gallery/publishers/${publisher}/vsextensions/${extension}/${version}/vspackage',
      format: 'zip.gz',
      entry: 'extension/out/src/chromeDebug.js',
    },
    templates: ['chrome'],
    launch: {
      url: 'http://localhost:1234/',
      webRoot: '${workspaceRoot}/www',
    },
    parameters: {},
    docs: 'https://github.com/microsoft/vscode-chrome-debug',
  },

  'local-lua-debugger-vscode': {
    name: 'local-lua-debugger-vscode',
    label: 'Lua (local-lua-debugger-vscode)',
    languages: ['lua'],
    adapter: 'lua-local',
    transport: 'stdio',
    command: ['node', '${gadgetRoot}/extension/debugAdapter.js'],
    check: ['node', '--version'],
    install: {
      kind: 'git',
      url: 'https://github.com/tomblind/local-lua-debugger-vscode.git',
      ref: 'd51ee2907b02d630be0fd62d243de184e26ad431',
      version: '0.3.3',
      build: [
        {command: ['npm', 'install'], cwd: '${payload}', label: 'install lua adapter dependencies'},
        {command: ['npm', 'run', 'build'], cwd: '${payload}', label: 'build lua adapter'},
      ],
      entry: 'extension/debugAdapter.js',
    },
    templates: ['lua'],
    launch: {
      type: 'lua-local',
      cwd: '${workspaceFolder}',
      extensionPath: '${gadgetDir}',
      workspacePath: '${workspaceRoot}',
      program: {
        lua: 'lua',
        file: '${file}',
        stopOnEntry: false,
      },
    },
    parameters: {},
    docs: 'https://github.com/tomblind/local-lua-debugger-vscode',
  },
}

var s_specs: dict<any> = {}
var s_errors: list<string> = []
var s_built = false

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

def Normalize(raw: any, index: number): dict<any>
  if type(raw) != v:t_dict
    s_errors->add('custom gadget #' .. index .. ': expected a Dictionary')
    return {}
  endif
  var spec = deepcopy(raw)
  var name = AsString(get(spec, 'name', ''))
  if name == ''
    s_errors->add('custom gadget #' .. index .. ': missing name')
    return {}
  endif
  if !has_key(spec, 'adapter') || AsString(get(spec, 'adapter', '')) == ''
    spec.adapter = name
  endif
  if !has_key(spec, 'command') || empty(AsList(get(spec, 'command', [])))
    s_errors->add('custom gadget ' .. name .. ': missing command')
    return {}
  endif
  if type(get(spec, 'command', [])) == v:t_string
    spec.command = [spec.command]
  endif
  if type(get(spec, 'languages', [])) != v:t_list
    spec.languages = []
  endif
  if type(get(spec, 'templates', [])) != v:t_list
    spec.templates = []
  endif
  if type(get(spec, 'install', {})) != v:t_dict
    spec.install = {kind: 'manual'}
  endif
  spec.name = name
  return spec
enddef

def CustomSpecs(): list<dict<any>>
  s_errors = []
  var raw: any = exists('g:vim9debug_custom_gadgets') ? g:vim9debug_custom_gadgets : []
  var entries: list<any> = []
  if type(raw) == v:t_list
    entries = raw
  elseif type(raw) == v:t_dict
    for [name, item] in items(raw)
      var value: any = item
      if type(value) == v:t_dict && !has_key(value, 'name')
        value = extend(deepcopy(value), {name: name})
      endif
      entries->add(value)
    endfor
  elseif !empty(raw)
    s_errors->add('g:vim9debug_custom_gadgets must be a List or Dictionary')
  endif

  var specs: list<dict<any>> = []
  var index = 0
  for entry in entries
    var spec = Normalize(entry, index)
    index += 1
    if !empty(spec)
      specs->add(spec)
    endif
  endfor
  return specs
enddef

def Build(): void
  var specs: dict<any> = {}
  for name in BUILTIN_ORDER
    specs[name] = deepcopy(BUILTINS[name])
  endfor
  for spec in CustomSpecs()
    specs[spec.name] = spec
  endfor
  s_specs = specs
  s_built = true
enddef

def Ensure(): void
  if !s_built
    Build()
  endif
enddef

# Re-read g:vim9debug_custom_gadgets (used by the tests and by :Vim9DebugUpdate).
legacy def vim9debug#gadgets#Reload(): bool
  Build()
  return true
enddef

legacy def vim9debug#gadgets#BuiltinNames(): list<string>
  return copy(BUILTIN_ORDER)
enddef

legacy def vim9debug#gadgets#Names(): list<string>
  Build()
  var names: list<string> = []
  for name in BUILTIN_ORDER
    names->add(name)
  endfor
  for spec in CustomSpecs()
    if index(names, spec.name) < 0
      names->add(spec.name)
    endif
  endfor
  return names
enddef

legacy def vim9debug#gadgets#All(): dict<any>
  Build()
  return deepcopy(s_specs)
enddef

legacy def vim9debug#gadgets#Has(name: string): bool
  return !empty(vim9debug#gadgets#Get(name))
enddef

legacy def vim9debug#gadgets#Get(name: string): dict<any>
  Build()
  var found = get(s_specs, name, {})
  return empty(found) ? {} : deepcopy(found)
enddef

legacy def vim9debug#gadgets#Errors(): list<string>
  Ensure()
  return copy(s_errors)
enddef

legacy def vim9debug#gadgets#RequiredKeys(): list<string>
  return copy(REQUIRED_KEYS)
enddef

legacy def vim9debug#gadgets#InstallKinds(): list<string>
  return copy(INSTALL_KINDS)
enddef

legacy def vim9debug#gadgets#Validate(spec: any): list<string>
  var errors: list<string> = []
  if type(spec) != v:t_dict
    return ['gadget must be a Dictionary']
  endif
  for key in REQUIRED_KEYS
    if !has_key(spec, key)
      errors->add('missing required key: ' .. key)
    endif
  endfor
  if has_key(spec, 'name') && AsString(get(spec, 'name', '')) == ''
    errors->add('name must be a non-empty string')
  endif
  if has_key(spec, 'command') && type(get(spec, 'command', [])) != v:t_list
    errors->add('command must be a non-empty List')
  elseif has_key(spec, 'command') && empty(AsList(get(spec, 'command', [])))
      && AsString(get(spec, 'transport', 'stdio')) !=# 'tcp'
    errors->add('command must be a non-empty List')
  endif
  if has_key(spec, 'install')
    var install: any = get(spec, 'install', {})
    if type(install) != v:t_dict
      errors->add('install must be a Dictionary')
    elseif has_key(install, 'kind') && index(INSTALL_KINDS, AsString(install.kind)) < 0
      errors->add('unknown install kind: ' .. AsString(install.kind))
    endif
  endif
  return errors
enddef

legacy def vim9debug#gadgets#Templates(name: string): list<string>
  var spec = vim9debug#gadgets#Get(name)
  var templates = AsList(get(spec, 'templates', []))
  var result: list<string> = []
  for id in templates
    result->add(AsString(id))
  endfor
  return result
enddef

# First gadget (and variant) that declares the given template id.
legacy def vim9debug#gadgets#ForTemplate(id: string): dict<any>
  for name in vim9debug#gadgets#Names()
    if index(vim9debug#gadgets#Templates(name), id) >= 0
      return {'gadget': name, 'variant': '', 'spec': vim9debug#gadgets#Get(name)}
    endif
    var spec = vim9debug#gadgets#Get(name)
    for [variant, value] in items(get(spec, 'variants', {}))
      if index(AsList(get(value, 'templates', [])), id) >= 0
        return {
          gadget: name,
          variant: variant,
          spec: vim9debug#gadgets#Variant(name, variant),
        }
      endif
    endfor
  endfor
  return {}
enddef

# Merge a gadget's variant over the gadget itself.
legacy def vim9debug#gadgets#Variant(name: string, variant: string = ''): dict<any>
  var spec = vim9debug#gadgets#Get(name)
  if empty(spec) || variant == ''
    return spec
  endif
  var variants = get(spec, 'variants', {})
  if type(variants) != v:t_dict || !has_key(variants, variant)
    return spec
  endif
  var merged = deepcopy(spec)
  var extra: dict<any> = get(variants, variant, {})
  for [key, value] in items(extra)
    merged[key] = deepcopy(value)
  endfor
  merged.variant = variant
  return merged
enddef

# Find a gadget by DAP adapterID (variants included).
legacy def vim9debug#gadgets#ByAdapter(adapter: string): dict<any>
  if adapter == ''
    return {}
  endif
  for name in vim9debug#gadgets#Names()
    var spec = vim9debug#gadgets#Get(name)
    if AsString(get(spec, 'adapter', '')) ==# adapter
      return {gadget: name, variant: '', spec: spec}
    endif
    if index(AsList(get(spec, 'adapter_aliases', [])), adapter) >= 0
      return {gadget: name, variant: '', spec: spec}
    endif
    var variants = get(spec, 'variants', {})
    if type(variants) == v:t_dict
      for variant in keys(variants)
        var merged = vim9debug#gadgets#Variant(name, variant)
        if AsString(get(merged, 'adapter', '')) ==# adapter
          return {gadget: name, variant: variant, spec: merged}
        endif
      endfor
    endif
  endfor
  return {}
enddef

legacy def vim9debug#gadgets#GadgetRoot(): string
  var root = exists('g:vim9debug_gadget_root') ? g:vim9debug_gadget_root : ''
  if type(root) != v:t_string || root == ''
    root = '~/.vim9debug/gadgets'
  endif
  var expanded = root
  try
    expanded = resolve(expand(root))
  catch
    expanded = expand(root)
  endtry
  return substitute(expanded, '/\+$', '', '')
enddef

legacy def vim9debug#gadgets#Dir(name: string): string
  return vim9debug#gadgets#GadgetRoot() .. '/' .. name
enddef

def ReplaceRoot(text: string, dir: string): string
  var result = text
  result = substitute(result, '\${gadgetRoot}', escape(dir, '\&'), 'g')
  result = substitute(result, '\${gadget_root}', escape(dir, '\&'), 'g')
  result = substitute(result, '\${gadgetDir}', escape(dir, '\&'), 'g')
  result = substitute(result, '\${userHome}', escape(expand('~'), '\&'), 'g')
  result = substitute(result, '\${pathSeparator}', '/', 'g')
  return result
enddef

# Public one-string expansion helper used by the configuration resolver for
# adapter-local environment values.
legacy def vim9debug#gadgets#ExpandPath(text: string, name: string): string
  return ReplaceRoot(text, vim9debug#gadgets#Dir(name))
enddef

# The adapter command for a gadget, with ${gadgetRoot} expanded and the
# gadget-local binary preferred when it has been installed.
legacy def vim9debug#gadgets#Command(name: string, variant: string = ''): list<string>
  var spec = variant == '' ? vim9debug#gadgets#Get(name) : vim9debug#gadgets#Variant(name, variant)
  if empty(spec)
    return []
  endif
  var dir = vim9debug#gadgets#Dir(name)
  var command: list<string> = []
  for part in AsList(get(spec, 'command', []))
    command->add(ReplaceRoot(AsString(part), dir))
  endfor
  var install = get(spec, 'install', {})
  var binary = AsString(get(install, 'binary', ''))
  if binary != '' && !empty(command)
    var local = dir .. '/bin/' .. binary
    if executable(local)
      if fnamemodify(command[0], ':t') ==# binary
        command[0] = local
      else
        command = [local] + command
      endif
    endif
  endif
  return command
enddef
