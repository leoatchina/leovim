#!/usr/bin/env python3
"""Run the isolated LSP usage-nav checks under headless Neovim.

Run from the repository root: python3 tests/lsp_usage_test.py

Two scripts run without sourcing conf.d/init.vim, the user config, or a language
server:

* tests/lsp_usage_test.lua drives conf.d/main/lua/lsp_usage.lua with synthetic
  LSP responses (encoding conversion, scope and jump selection).
* tests/lsp_usage_integration_test.lua loads conf.d/main/lua/lsp.lua with the
  plugin modules stubbed and the LSP API faked, then checks M.UsageNav itself.

NVIM may select the editor executable; a missing Neovim fails the run instead of
counting as a pass.
"""
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = [ROOT / "tests" / "lsp_usage_test.lua",
           ROOT / "tests" / "lsp_usage_integration_test.lua"]


def find_nvim():
    candidates = [
        os.environ.get("NVIM"),
        str(Path.home() / ".local/bin/nvim"),
        str(Path.home() / ".local/nvim-linux-x86_64/bin/nvim"),
        shutil.which("nvim"),
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file() and os.access(candidate, os.X_OK):
            return candidate
    return None


def main():
    nvim = find_nvim()
    if not nvim:
        print("lsp_usage: no executable nvim found (set NVIM to override)", file=sys.stderr)
        return 1

    version = subprocess.run([nvim, "--version"], text=True, capture_output=True, timeout=30)
    print(f"nvim: {version.stdout.splitlines()[0]}", flush=True)

    env = dict(os.environ, LEOVIM_ROOT=str(ROOT))
    for script in SCRIPTS:
        print(f"== {script.name}", flush=True)
        result = subprocess.run(
            [nvim, "--headless", "-u", "NONE", "-l", str(script)],
            text=True,
            capture_output=True,
            timeout=120,
            cwd=ROOT,
            env=env,
        )
        sys.stdout.write(result.stdout)
        if result.stderr:
            # Headless Neovim prints unrelated startup chatter on stderr; keep
            # it visible but do not treat it as failure.
            sys.stderr.write(result.stderr)
        if result.returncode != 0:
            print(f"lsp_usage: FAILED in {script.name} (exit {result.returncode})",
                  file=sys.stderr)
            return result.returncode

    print("lsp_usage: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
