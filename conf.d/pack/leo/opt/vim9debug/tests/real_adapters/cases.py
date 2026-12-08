"""Declarative real-adapter acceptance cases.

The orchestrator keeps these entries deliberately small: every case uses the
built-in gadget/template defaults and supplies only the fixture-specific
program, runtime path, URL, or port needed in a headless Linux workspace.
"""

CPP_PROGRAM = """#include <cstdio>
int main() {
  int marker = 41;
  std::printf("%d\\n", marker);
  return 0;
}
"""

CSHARP_PROGRAM = """using System;

class Program {
  static void Main() {
    int marker = 41;
    Console.WriteLine(marker);
  }
}
"""

FIREFOX_PROFILE_PREFS = """user_pref(\"devtools.chrome.enabled\", true);
user_pref(\"devtools.debugger.prompt-connection\", false);
user_pref(\"devtools.debugger.remote-enabled\", true);
user_pref(\"browser.shell.checkDefaultBrowser\", false);
user_pref(\"browser.startup.homepage_override.mstone\", \"ignore\");
user_pref(\"browser.uitour.enabled\", false);
user_pref(\"browser.warnOnQuit\", false);
"""

WEB_INDEX = """<!doctype html>
<html><head><meta charset="utf-8"><script src="/app.js"></script></head>
<body>vim9debug real adapter fixture</body></html>
"""

CASES = {
    "debugpy": {
        "gadget": "debugpy",
        "adapter": "debugpy",
        "language": "python",
        "program_name": "main.py",
        "program": "marker = 41\nprint(marker)\n",
        "breakpoint_line": 2,
        "watch": "marker",
        "watch_expected": "41",
        "provision": [],
        "runtime_tools": ["python3"],
        "launch": {},
    },
    "vscode-cpptools": {
        "gadget": "vscode-cpptools",
        "adapter": "cppdbg",
        "language": "cpp",
        "program_name": "main.cpp",
        "program": CPP_PROGRAM,
        "binary_name": "main-cpp",
        "breakpoint_line": 4,
        "watch": "marker",
        "watch_expected": "41",
        "provision": ["gdb"],
        "runtime_tools": ["g++", "gdb"],
        "compile": "cpp",
        "launch": {},
    },
    "CodeLLDB": {
        "gadget": "CodeLLDB",
        "adapter": "lldb",
        "language": "cpp",
        "program_name": "main.cpp",
        "program": CPP_PROGRAM,
        "binary_name": "main-lldb",
        "breakpoint_line": 4,
        "watch": "marker",
        "watch_expected": "41",
        "provision": [],
        "runtime_tools": ["g++"],
        "compile": "cpp",
        "launch": {},
    },
    "delve": {
        "gadget": "delve",
        "adapter": "go",
        "language": "go",
        "program_name": "main.go",
        "program": 'package main\n\nimport "fmt"\n\nfunc main() {\n\tmarker := 41\n\tfmt.Println(marker)\n}\n',
        "breakpoint_line": 7,
        "watch": "marker",
        "watch_expected": "41",
        "provision": ["go"],
        "runtime_tools": [],
        "extra_files": {"go.mod": "module vim9debugreal\n\ngo 1.25\n"},
        "launch": {},
    },
    "vscode-js-debug": {
        "gadget": "vscode-js-debug",
        "adapter": "vscode-js-debug",
        "language": "javascript",
        "program_name": "main.js",
        "program": "const marker = 41;\nconsole.log(marker);\n",
        "breakpoint_line": 2,
        "watch": "marker",
        "watch_expected": "41",
        "provision": ["node"],
        "runtime_tools": [],
        "launch": {"console": "internalConsole"},
    },
    "vscode-java-debug": {
        "gadget": "vscode-java-debug",
        "adapter": "vscode-java",
        "language": "java",
        "program_name": "Main.java",
        "program": "public class Main {\n  public static void main(String[] args) {\n    int marker = 41;\n    System.out.println(marker);\n  }\n}\n",
        "breakpoint_line": 4,
        "watch": "marker",
        "watch_expected": "41",
        "provision": ["jdtls"],
        "runtime_tools": ["java", "javac"],
        "compile": "java",
        "external_service": "java_lsp",
        "launch": {
            "mainClass": "Main",
            "stopOnEntry": False,
        },
    },
    "tclpro": {
        "gadget": "tclpro",
        "adapter": "tclpro",
        "language": "tcl",
        "program_name": "main.tcl",
        "program": "set marker 41\nputs $marker\n",
        "breakpoint_line": 2,
        "watch": "marker",
        "watch_expected": "41",
        "provision": [],
        "runtime_tools": ["tclsh", "make", "gcc"],
        "launch": {},
    },
    "netcoredbg": {
        "gadget": "netcoredbg",
        "adapter": "netcoredbg",
        "language": "csharp",
        "program_name": "Program.cs",
        "program": CSHARP_PROGRAM,
        "binary_name": "NetFixture.dll",
        "breakpoint_line": 6,
        "watch": "marker",
        "watch_expected": "41",
        "provision": ["dotnet"],
        "runtime_tools": [],
        "compile": "csharp",
        "extra_files": {
            "NetFixture.csproj": "<Project Sdk=\"Microsoft.NET.Sdk\">\n  <PropertyGroup>\n    <OutputType>Exe</OutputType>\n    <TargetFramework>net8.0</TargetFramework>\n    <DebugType>portable</DebugType>\n    <DebugSymbols>true</DebugSymbols>\n  </PropertyGroup>\n</Project>\n",
        },
        "launch": {"console": "internalConsole"},
    },
    "vscode-bash-debug": {
        "gadget": "vscode-bash-debug",
        "adapter": "vscode-bash",
        "language": "bash",
        "program_name": "main.sh",
        "program": "#!/usr/bin/env bash\nmarker=41\nprintf '%s\\n' \"$marker\"\n",
        "breakpoint_line": 3,
        "watch": "marker",
        "watch_expected": "41",
        "provision": ["node"],
        "runtime_tools": ["bash"],
        "launch": {},
    },
    "vscode-php-debug": {
        "gadget": "vscode-php-debug",
        "adapter": "vscode-php-debug",
        "language": "php",
        "program_name": "main.php",
        "program": "<?php\n$marker = 41;\necho $marker, \"\\n\";\n",
        "breakpoint_line": 3,
        "watch": "marker",
        "watch_expected": "41",
        "provision": ["node", "php"],
        "runtime_tools": ["php"],
        "runtime_probe": "php_xdebug",
        "launch": {"externalConsole": False, "hostname": "127.0.0.1", "port": 9003},
    },
    "vscode-firefox-debug": {
        "gadget": "vscode-firefox-debug",
        "adapter": "firefox",
        "language": "javascript",
        "program_name": "app.js",
        "program": "const marker = 41;\nconsole.log(marker);\n",
        "breakpoint_line": 2,
        "watch": "marker",
        "watch_expected": "41",
        "provision": ["node", "firefox"],
        "runtime_tools": [],
        "extra_files": {"index.html": WEB_INDEX, ".firefox-profile/user.js": FIREFOX_PROFILE_PREFS},
        "web_server": True,
        "launch": {"reAttach": False},
    },
    "debugger-for-chrome": {
        "gadget": "debugger-for-chrome",
        "adapter": "chrome",
        "language": "javascript",
        "program_name": "app.js",
        "program": "const marker = 41;\nconsole.log(marker);\n",
        "breakpoint_line": 2,
        "watch": "marker",
        "watch_expected": "41",
        "provision": ["node"],
        "runtime_tools": ["google-chrome"],
        "extra_files": {"index.html": WEB_INDEX},
        "web_server": True,
        "launch": {},
    },
    "local-lua-debugger-vscode": {
        "gadget": "local-lua-debugger-vscode",
        "adapter": "lua-local",
        "language": "lua",
        "program_name": "main.lua",
        "program": "local marker = 41\nprint(marker)\n",
        "breakpoint_line": 2,
        "watch": "marker",
        "watch_expected": "41",
        "provision": ["node", "lua"],
        "runtime_tools": [],
        "launch": {},
    },
}

BUILTIN_ORDER = [
    "debugpy",
    "vscode-cpptools",
    "CodeLLDB",
    "delve",
    "vscode-js-debug",
    "vscode-java-debug",
    "tclpro",
    "netcoredbg",
    "vscode-bash-debug",
    "vscode-php-debug",
    "vscode-firefox-debug",
    "debugger-for-chrome",
    "local-lua-debugger-vscode",
]
