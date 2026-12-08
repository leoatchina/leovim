# vim9debug

`vim9debug` 是一个用纯 Vim9 script 编写的 Vim 调试前端。它复刻 vimspector 的主要调试工作区，但不依赖 `+python` / `+python3`，也不需要额外 helper 进程。

插件基于 Vim 9.1 原生能力实现：`job_start()`、`ch_open()` raw channel、`json_encode()` / `json_decode()`、popup、WinBar、signs 和 timer。

## 功能范围

1. **调试适配器安装**：内置十三个 vimspector 对标 debug adapter 的异步安装流程，并继续通过 `g:vim9debug_custom_gadgets` 扩展其他 adapter。
2. **调试变量显示**：实现 DAP client（stdio 和 TCP），把 `stopped -> threads -> stackTrace -> scopes -> variables` 链路渲染到 Variables、Watches、StackTrace、Code 和 Output 窗口。
3. **模板和参数**：读取 `.vim9debug.json` / `.vimspector.json`，提供内置启动模板，并支持 `${...}` 变量展开和列表参数拼接。

## 环境要求

- **Vim 9.1 或更高版本**，需要 `+job`、`+channel`、`+timers`、`+popupwin` 和 `+signs`。
- 不支持 **Neovim**：Neovim 不运行 `vim9script`，插件入口会主动拒绝加载。
- 被调试语言和 adapter 自身的运行时需要用户另行安装，例如 debugpy 需要 `python3`，vscode-js-debug、vscode-bash-debug、PHP/浏览器和 Lua adapter 需要 `node`，delve 需要 Go 工具链，tclpro 需要 Tcl 和 C 构建工具。
- `python3` 只用于运行测试中的 mock DAP adapter 和验收脚本；插件本身不使用 Python，也没有 `+python`/`+python3` bridge。

## 安装插件

使用 Vim 原生 package 目录：

```sh
mkdir -p ~/.vim/pack/debug/start
ln -s ~/projects/vim9debug/vim9debug ~/.vim/pack/debug/start/vim9debug
```

或者在 `vimrc` 中直接加入 `runtimepath`：

```vim
set runtimepath+=~/projects/vim9debug/vim9debug
```

检查插件是否加载：

```vim
:VimDebugInfo
```

生成 help tags 并阅读完整手册：

```vim
:helptags ~/.vim/pack/debug/start/vim9debug/doc
:help vim9debug
```

## 快速开始

以 Python 为例：

```vim
" Install the debug adapter asynchronously.
:Vim9DebugInstall debugpy

" Check installation state.
:echo vim9debug#installer#Status('debugpy')

" Generate ./.vim9debug.json from the built-in Python template.
:call vim9debug#config#Generate('python')
```

编辑生成的 `.vim9debug.json`，确认 `program`、`args` 和 `cwd` 符合项目结构，然后启动调试：

```vim
:Vim9DebugStart
```

`:Vim9DebugStart` 是常用入口：它会打开或聚焦调试工作区；如果能从当前文件向上找到 `.vim9debug.json` 或 `.vimspector.json`，并且当前没有活动会话，还会自动解析默认配置并启动 adapter。

如果需要显式选择配置、传入覆盖参数，或在工作区已打开后重新解析配置，可以直接调用：

```vim
:call vim9debug#config#Start()
:call vim9debug#config#Start('', 'Python: Launch current file', {'parameters': {'args': ['--verbose']}})
```

也可以绕过配置文件，用手工构造的 Dictionary 启动 DAP 会话：

```vim
:call vim9debug#dap#Start({'adapter': 'debugpy', 'transport': 'stdio',
      \ 'command': ['python3', '-m', 'debugpy.adapter'],
      \ 'launch': {'program': expand('%:p')}})
```

## 安装和更新 debug adapter

`:Vim9DebugInstall` 和 `:Vim9DebugUpdate` 由 `plugin/vim9debug.vim` 在插件启动时直接注册，不需要先调用任何 `vim9debug#installer#*` 函数。

```vim
" Install one gadget.
:Vim9DebugInstall debugpy

" Install one gadget from a local archive; useful for offline installation.
:Vim9DebugInstall CodeLLDB /path/to/codelldb-linux-x64.vsix

" Update one or more gadgets.
:Vim9DebugUpdate debugpy
:Vim9DebugUpdate debugpy delve

" Without arguments, update every installed gadget.
:Vim9DebugUpdate
```

安装任务通过 `job_start()` 异步执行。安装前会用 `executable()` 检查各阶段命令的 `command[0]` 是否可执行；缺失时会返回 `missing dependencies: ...`。成功安装后会在对应 gadget 目录写入 `.installed` 标记文件。

默认安装根目录是 `~/.vim9debug/gadgets`，可用下面的变量修改：

```vim
let g:vim9debug_gadget_root = '~/.local/share/vim9debug/gadgets'
```

## 调试工作区

`:Vim9DebugStart [auto|horizontal|vertical]` 打开独立 debug tab。工作区包含五个主窗口和两个辅助区域：

| 区域 | 内容 | 主要操作 |
|---|---|---|
| Variables | 当前帧的作用域和变量树 | 展开/折叠、修改值、读取内存 |
| Watches | 用户表达式及其结果树 | 添加、删除、展开、修改值 |
| StackTrace | 线程和调用栈帧 | `<CR>` 跳转到帧 |
| Code | 源码、程序计数器和断点 sign | 继续、暂停、单步、停止、重启 |
| Output | Console、stderr、Server、Vim9Debug 分类输出 | 切换分类、查看日志 |
| Eval popup | `:Vim9DebugEval` 或 hover 求值结果 | 浮层显示 |
| Breakpoints | 全部断点列表 | 删除、开关、编辑、保存、加载 |

布局模式：

- `horizontal`：Variables、Watches、StackTrace 位于左侧 sidebar。
- `vertical`：Variables、Watches、StackTrace 位于顶部区域。
- `auto`：根据终端尺寸自动选择；默认宽度阈值是 `149`，高度阈值是 `50`。

使用的主要 sign：`vim9debugPC`、`vim9debugPCBP`、`vim9debugNonActivePC`、`vim9debugBP`、`vim9debugBPCond`、`vim9debugBPLog`、`vim9debugBPDisabled`、`vim9debugCurrentThread`、`vim9debugCurrentFrame`。

## 命令

除诊断命令 `:VimDebugInfo` 外，用户命令都以 `Vim9Debug` 开头；公开函数统一使用 `vim9debug#` 前缀。

| 命令 | 作用 |
|---|---|
| `:Vim9DebugStart [auto\|horizontal\|vertical]` | 打开或聚焦工作区；发现配置时可自动启动调试 |
| `:Vim9DebugReset` | 关闭工作区，停止会话并清理 sign、popup 和菜单 |
| `:VimDebugInfo` | 输出并返回当前状态 Dictionary |
| `:Vim9DebugBreakpoints` | 显示断点管理窗口 |
| `:Vim9DebugShowOutput [category]` | 聚焦 Output，可切换到指定分类 |
| `:Vim9DebugNextOutput` | 循环切换 Output 分类 |
| `:Vim9DebugToggleLog` | 显示插件日志分类 `Vim9Debug` |
| `:Vim9DebugEval [expr]` | 在当前帧中求值并显示 Eval popup |
| `:Vim9DebugWatch [expr]` | 添加 watch 表达式 |
| `:Vim9DebugDeleteWatch` | 删除光标所在的根 watch 表达式 |
| `:Vim9DebugExpandVariable` | 展开或折叠光标所在变量 |
| `:Vim9DebugSetVariableValue` | 对光标所在变量执行 `setVariable` |
| `:Vim9DebugReadMemory` | 对光标所在变量执行 `readMemory` |
| `:Vim9DebugContinue` / `:Vim9DebugPause` | 继续执行 / 中断执行 |
| `:Vim9DebugStop` | 终止当前调试会话和 adapter |
| `:Vim9DebugRestart` | 使用相同配置重启会话 |
| `:Vim9DebugStepOver` / `:Vim9DebugStepInto` / `:Vim9DebugStepOut` | 单步跳过 / 步入 / 步出 |
| `:Vim9DebugWriteSessionFile [file]` | 保存断点、watch 和配置 |
| `:Vim9DebugReadSessionFile [file]` | 恢复会话文件 |
| `:Vim9DebugInstall {gadget} [archive]` | 安装 gadget，可选用本地归档 |
| `:Vim9DebugUpdate [gadget ...]` | 更新指定 gadget；无参数时更新所有已安装项 |

更完整的 API 说明见 `doc/vim9debug.txt` 中的 `:help vim9debug-api`。

## 内置 debug adapter

内置 gadget 对齐本地 vimspector 参考实现的 13 项；前 5 项保持既有顺序和兼容 adapter ID，其余 8 项追加。压缩包和仓库版本固定，归档在安装前验证 SHA-256；当前真实验收范围是 Linux x86_64，其他平台定义保留但不宣称已验证。

| Gadget | DAP adapter | 语言 | Transport | 安装类型 | 内置模板 |
|---|---|---|---|---|---|
| `debugpy` | `debugpy` | Python | stdio | pip 1.8.22 | `python` |
| `vscode-cpptools` | `cppdbg` | C、C++、Rust | stdio | archive 1.32.2 | `c`、`cpp` |
| `CodeLLDB` | `lldb` | Rust、C++ | stdio | archive v1.12.3 | `rust`、`cpp` |
| `delve` | `go` | Go | TCP（受管进程） | go v1.27.2 | `go` |
| `vscode-js-debug` | `vscode-js-debug` | JavaScript、TypeScript | TCP（受管进程） | archive v1.140.1 | `javascript`、`typescript` |
| `vscode-java-debug` | `vscode-java` | Java | TCP（连接 JDT LS DAP 端口） | archive 0.60.0 | `java` |
| `tclpro` | `tclpro` | Tcl | stdio | git 固定提交 + make | `tcl` |
| `netcoredbg` | `netcoredbg` | C#、F#、VB.NET | stdio | archive 3.1.3-1062 | `csharp`、`fsharp`、`vbnet` |
| `vscode-bash-debug` | `vscode-bash` | Bash | stdio | archive 0.3.9 | `bash` |
| `vscode-php-debug` | `vscode-php-debug` | PHP/Xdebug | stdio | archive v1.40.2 | `php` |
| `vscode-firefox-debug` | `firefox` | Web/Firefox | stdio | archive 2.9.8 | `firefox` |
| `debugger-for-chrome` | `chrome` | Web/Chrome | stdio | archive 4.13.0 | `chrome` |
| `local-lua-debugger-vscode` | `lua-local` | Lua | stdio | git release-0.3.3 + npm build | `lua` |

兼容说明：旧配置仍可通过 `vscode-js-debug` 的 `bash` variant 使用原 `bash` adapter ID 和 `node_modules/bash-debug-adapter` 启动路径；原版 `js-debug` adapter ID 也会解析到 `vscode-js-debug`（初始化时仍上报既有 ID `vscode-js-debug`）。原版 `vscode-cpptools`、`CodeLLDB`、`delve` adapter ID 同样作为兼容别名解析，内置模板继续使用既有 `cppdbg`、`lldb`、`go`。新 Bash 模板使用独立的 `vscode-bash-debug` / `vscode-bash`。更新 `vscode-js-debug` 时会保留既有 `node_modules`，避免覆盖旧 Bash 产物。

支持的安装类型：`pip`、`go`、`npm`、`git`、`archive`、`manual`。内建安装先写入 `<gadget>.install/payload`，校验入口文件后才发布到最终目录；失败会清理暂存目录并保留旧安装。

## 扩展 gadget registry

通过 `g:vim9debug_custom_gadgets` 添加新 adapter，或覆盖同名内置 gadget：

```vim
let g:vim9debug_custom_gadgets = [
      \ {
      \   'name': 'php',
      \   'adapter': 'php',
      \   'languages': ['php'],
      \   'transport': 'stdio',
      \   'command': ['${gadgetRoot}/bin/php-dap'],
      \   'install': {'kind': 'manual'},
      \   'templates': [],
      \ },
      \ ]
```

规则：

- `name`、`adapter` 和 `command` 是必需项；`command` 可以是字符串或列表。
- 自定义 gadget 与内置 gadget 同名时，在原位置覆盖内置项。
- 新名称会追加到 registry 末尾。
- 无效条目会被跳过，并可通过 `vim9debug#gadgets#Errors()` 查看。
- `command` 和 `check` 中可使用 `${gadgetRoot}`、`${gadget_root}`、`${gadgetDir}`；TCP 受管进程还可使用 `${port}`、`${host}`。如果 gadget 的 `install.binary` 已安装到 `bin/<binary>`，adapter command 会优先使用这个本地二进制。

可用 `vim9debug#gadgets#Names()`、`vim9debug#gadgets#All()`、`vim9debug#gadgets#Get()`、`vim9debug#gadgets#ByAdapter()` 检查 registry。

## 配置文件

插件从当前文件目录向上查找配置文件；每个目录先检查 `.vim9debug.json`，再检查 `.vimspector.json`，找到第一个文件后停止。

典型配置：

```json
{
  "version": 1,
  "default": "Python: Launch current file",
  "adapters": {
    "debugpy": {
      "command": ["python3", "-m", "debugpy.adapter"],
      "transport": "stdio"
    }
  },
  "parameters": { "args": [] },
  "configurations": {
    "Python: Launch current file": {
      "adapter": "debugpy",
      "request": "launch",
      "configuration": {
        "program": "${file}",
        "args": ["*${args}"]
      },
      "parameters": { "args": [] }
    }
  }
}
```

要点：

- `adapters` 中的条目优先于 gadget registry，适合指向已经手工安装的 adapter。
- `request` 支持 `launch` 或 `attach`。
- `vim9debug#config#Resolve()` 会合并全局 `parameters`、配置内 `parameters` 和调用侧 `overrides`，展开 `${...}` 后生成 `vim9debug#session#Start()` 需要的结构。
- 未解析变量保留原文，并记录在 `unresolved` 和 `vim9debug#templates#LastUnresolved()` 中。

生成配置模板：

```vim
" Write ./.vim9debug.json.
:call vim9debug#config#Generate('python')

" Write ./.vimspector.json.
:call vim9debug#config#GenerateVimspector('go')

" Write one file per built-in template into a directory.
:call vim9debug#config#GenerateAll('~/tmp/vim9debug-configs')
```

内置模板：`python`、`c`、`cpp`、`rust`、`go`、`javascript`、`typescript`、`bash`、`java`、`tcl`、`csharp`、`fsharp`、`vbnet`、`php`、`firefox`、`chrome`、`lua`。

## `${...}` 模板语法

| 语法 | 含义 |
|---|---|
| `${name}` | 读取上下文、`env:VAR` 或内置计算变量 |
| `${name:default}` | 未知名称使用 `default`；默认值中可以嵌套 `${...}` |
| `$$` | 字面值 `$` |
| `*${name}` | 列表拼接；List 逐项插入，标量按 POSIX shell 风格拆分 |

内置计算变量：`workspaceRoot`、`workspaceFolder`、`cwd`、`file`、`absoluteFile`、`relativeFile`、`fileDirname`、`fileBasename`、`fileBasenameNoExtension`、`fileExtname`、`userHome`、`home`、`gadgetRoot`、`pathSeparator`、`configFile`、`configDir`、`hostname`、`timestamp`。

`vim9debug#templates#ExpandStrict()` 会把未解析变量视为错误；`vim9debug#templates#SplitArgs()` 暴露同一个参数拆分器。

## 变量、watch 和求值

- Variables 默认展开 scopes，并按 `variablesReference` 缓存子节点。
- `<CR>` 展开或折叠有子节点的变量。
- `<C-CR>` / `<leader><CR>` 打开 `setVariable` 提示。
- `<leader>m` 执行 `readMemory`，并在 Output 中显示十六进制转储。
- Watches 以 `expr = value (type)` 显示；带 `variablesReference` 的结果可以继续展开。
- `:Vim9DebugDeleteWatch` 只接受根 watch 行，不会删除 prompt 行或子变量行。
- 当通过 `g:vim9debug_enable_auto_hover` 启用 hover 时，balloon 求值不会阻塞同步回调；迟到的 hover 响应会被丢弃，只有最新请求能打开 popup。

上述窗口内按键可通过 `g:vim9debug_mappings` 覆盖。

## 断点

`:Vim9DebugBreakpoints` 打开断点管理窗口。支持源断点、条件断点、log breakpoint、禁用断点、函数断点和 exception breakpoint，并分别通过 `setBreakpoints`、`setFunctionBreakpoints`、`setExceptionBreakpoints` 发送给 adapter。

`Save` / `Load` 使用会话文件，默认文件名是 `.vim9debug.session`，可用 `g:vim9debug_session_file_name` 修改。

## 常用选项

界面选项通过 `g:vim9debug_<name>` 设置：

| 选项 | 默认值 | 含义 |
|---|---|---|
| `ui_mode` | `auto` | `auto`、`horizontal` 或 `vertical` |
| `sidebar_width` | `50` | horizontal 模式 sidebar 宽度 |
| `topbar_height` | `15` | vertical 模式顶部区域高度 |
| `bottombar_height` | `10` | Output / Breakpoint 底部区域高度 |
| `code_minwidth` | `82` | Code 窗口最小宽度 |
| `code_minheight` | `20` | Code 窗口最小高度 |
| `terminal_minwidth` / `terminal_maxwidth` | `10` / `80` | Output 宽度边界 |
| `terminal_minheight` / `terminal_maxheight` | `5` / `15` | Output 高度边界 |
| `disassembly_height` | `20` | 预留反汇编窗口高度 |
| `variables_display_mode` | `compact` | Variables 渲染模式 |
| `enable_winbar` | `true` | 是否绘制 WinBar |
| `enable_auto_hover` | `true` | 是否启用 `balloonexpr` hover 求值 |
| `session_file_name` | `.vim9debug.session` | 默认会话文件 |
| `toggle_disables_breakpoint` | `false` | 断点 toggle 是禁用还是删除 |
| `sign_priority` | 见 `:help vim9debug` | 各类 sign 优先级 |
| `mappings` | 见 `:help vim9debug` | 各窗口按键映射 |

安装和 registry 使用两个独立全局变量：`g:vim9debug_gadget_root`（默认 `~/.vim9debug/gadgets`）和 `g:vim9debug_custom_gadgets`（默认空列表）。

## 生命周期事件

插件保留与原插件一致的用户事件，便于迁移已有配置：

- `User Vim9DebugUICreated`
- `User Vim9DebugUIDestroyed`
- `User Vim9DebugJumpedToFrame`
- `User Vim9DebugDebugEnded`

## 测试和验收

最终验收入口：

```sh
cd ~/projects/vim9debug/vim9debug
python3 tests/check_acceptance.py --timeout 330
```

该脚本会在干净的 Vim 进程中运行五个测试套件，并拒绝部分通过、跳过或文档审计失败的结果。

也可以直接运行 Vim 测试控制器：

```sh
cd ~/projects/vim9debug/vim9debug
vim --clean -Nu NONE -Es \
  -c "set rtp+=$PWD" \
  -c 'runtime plugin/vim9debug.vim' \
  -S "$PWD/tests/run_all.vim" -c 'qall!'
```

`tests/run_all.vim` 默认把报告写到 `/tmp/vim9debug-run_all.log`。可用 `VIM9DEBUG_TEST_ONLY=ui,dap` 缩小范围，但缩小范围后的运行不能视为完整验收。

测试边界：

- DAP 测试使用 `tests/mock_dap_server.py`，验证协议分帧、传输、变量链路、竞态和断线处理。
- installer 测试使用本地 archive 覆盖离线安装流程。
- mock 和离线测试不能证明 13 个真实 adapter 在所有平台上的版本可用性；真实 adapter 仍需按目标平台、版本和语言运行时单独验证。

真实 adapter 验收入口（默认覆盖 13 个内置 gadget）：

```sh
cd ~/projects/vim9debug/vim9debug
python3 tests/check_real_adapters.py
```

该入口先运行 `tests/check_acceptance.py` 的离线五套件基线（`--skip-baseline` 只用于子集诊断，完整矩阵跳过时不得判为通过），随后在独立目录中为每项准备隔离 `HOME`、gadget 根目录和工作区，并在 `/tmp/vim9debug-real-provisioned` 缓存固定版本工具链；下载和归档均带固定摘要。除语言 runtime 归档外，验收器还会按需解包固定版本 gdb、PHP 与 Xdebug Debian 包；PHP Xdebug 使用随机回环端口。基础系统工具链也按精确版本锁定：Python 3.13.2、GCC/G++ 13.3.0、GNU Make 4.3、Bash 5.2.21、OpenJDK 21.0.12、Tcl 8.6.14、Chrome 143.0.7499.169；版本不符记为 `environment_blocked`，不会静默改变矩阵。报告写入同一运行目录的 `report.json` 和 `report.md`，默认一次覆盖 13/13 并记录 `matrix_complete`、版本、工具链摘要及各阶段证据。任一阶段失败时退出码非零；`pass`、`plugin_failure`、`upstream_incompatible`、`environment_blocked` 和 `not_run` 不互相外推。

2026-12-07 Linux x86_64 单次统一矩阵（13/13，`matrix_complete=true`）的原始证据为 `/tmp/vim9debug-real-matrix-final3/report.json` 与 `report.md`。结合 2026-12-08 cpptools 内置模板复验和当前“原因未明不归责”规则，当前结论重述为：5 项完整通过、5 项插件失败、2 项上游不兼容、1 项因时序不稳定而未完成判定（`not_run`）、0 项环境阻塞。

| Gadget | 实测结论 | 关键证据 |
|---|---|---|
| `debugpy` | 通过 | initialize、断点、变量 `marker=41`、继续、清理均通过 |
| `vscode-cpptools` | 插件失败 | 固定 gdb `15.1-1ubuntu1~24.04.1` Debian 包按摘要隔离解包；以内置模板路径验收时 OpenDebugAD7 使用 `runInTerminal`，debuggee 直接退出且未命中断点。上游 `pipeTransport` 曾作为诊断路径跑通，但因绕开插件 `runInTerminal`，不计为通过 |
| `CodeLLDB` | 通过 | C++ fixture 断点、变量、继续、清理均通过 |
| `delve` | 通过 | Go 1.25.5 + dlv v1.27.2；断点、变量、继续、清理均通过 |
| `vscode-js-debug` | 上游不兼容 | js-debug 使用 DAP 反向请求 `startDebugging` 嵌套子会话；插件按设计拒绝嵌套会话 |
| `vscode-java-debug` | 通过 | JDT LS 1.50.0 + vscode-java-debug extension 0.60.0（server plugin jar 0.53.2）；断点、变量、继续、清理均通过 |
| `tclpro` | 插件失败 | 命中 breakpoint 且栈帧可读；回归断言 `frame_zero_scopes_regression` 证明 frame `id=0` 后插件未请求 scopes |
| `netcoredbg` | 插件失败 | .NET fixture 命中 breakpoint；`frame_zero_scopes_regression` 失败，scopes hook 为 0 |
| `vscode-bash-debug` | 插件失败 | adapter 发出 stopped(`reason=break`) 后才收到 launch accepted，插件生命周期相位被覆盖；`frame_id=0`、`frames=3`、`scopes=0`，variables 链路未建立 |
| `vscode-php-debug` | 通过 | 固定 PHP `8.3.6-0maysync1` 与 Xdebug `3.2.0` Debian 包按摘要隔离解包；adapter 监听随机回环端口，断点/变量/继续/清理均通过 |
| `vscode-firefox-debug` | 上游不兼容 | adapter initialize 成功，但连接自身启动的 Firefox 失败：`ECONNREFUSED 127.0.0.1:6000` |
| `debugger-for-chrome` | 未完成判定 | 统一矩阵中页面已加载并输出 `41`，但 `setBreakpoints` 超时；既往单项重试曾通过。该时序结果不能证明上游或插件单方责任，当前分类为 `not_run`/inconclusive，不归责 |
| `local-lua-debugger-vscode` | 插件失败 | 命中 breakpoint 且 frame `id=0`；`frame_zero_scopes_regression` 失败，scopes/variables 未请求 |

上述矩阵只覆盖 Linux x86_64 和列出的固定版本；不代表其他操作系统、架构、浏览器版本或语言运行时已兼容。

## 第三方许可

registry 中的版本、下载地址、校验和与 adapter ID 对齐本地 vimspector 参考实现；归因和上游 adapter 项目列表见 `THIRD_PARTY_NOTICES.md`。adapter 二进制不由本仓库分发，安装后仍受各上游项目自身许可约束。

## Non-goals

以下内容是明确非目标：

- **Neovim 支持**：Neovim 不运行 `vim9script`。
- **全平台/全语言运行时验收**：13 个 gadget 已内置；Linux x86_64 真实矩阵以实测报告为准，其他平台、完整嵌套子会话和完整终端仿真不作为本轮验收承诺；`vscode-cpptools` 的上游 `pipeTransport` 诊断结果不作为内置模板验收通过。
- **Python bridge**：没有 `+python3` 依赖、嵌入 Python 进程或兼容 shim。
- **安装语言运行时**：installer 只安装 adapter，不安装编译器、解释器或语言工具链。
- **Windows 验收**：代码尽量避免平台假设，但当前验收入口面向 Linux 环境。
