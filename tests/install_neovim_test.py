#!/usr/bin/env python3
"""Offline tests for the inline Neovim install block and scripts/ni.sh.

The install block is copied verbatim from install.sh into a small harness and
run with HOME pointing at a temporary directory. Only wget is replaced by a
PATH shim; tar extraction and file layout checks are real.

Run from the repository root: python3 tests/install_neovim_test.py
"""
import io
import os
import shutil
import subprocess
import tarfile
import tempfile
import textwrap
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INSTALL_SH = ROOT / "install.sh"
LAUNCHER = ROOT / "scripts" / "ni.sh"
BASH = shutil.which("bash") or "/bin/bash"
SH = shutil.which("sh") or "/bin/sh"

X86_URL = "https://github.com/neovim/neovim-releases/releases/download/v0.12.5/nvim-linux-x86_64.tar.gz"

WGET_SHIM = """\
#!/bin/sh
url=$1
printf '%s\\n' "$url" >> "$NEO_TEST_URLS"
if [ -n "${NEO_TEST_WGET_FAIL:-}" ]; then
  printf 'wget: simulated network failure\\n' >&2
  exit 4
fi
cp "$NEO_TEST_ARCHIVE" "$(basename "$url")"
"""

NVIM_STUB = """\
#!/bin/sh
printf 'NVIM v0.12.5\\n'
exit 0
"""


def build_archive(path, package):
    data = NVIM_STUB.encode()
    with tarfile.open(path, "w:gz") as archive:
        directory = tarfile.TarInfo(f"{package}/bin")
        directory.type = tarfile.DIRTYPE
        directory.mode = 0o755
        archive.addfile(directory)
        info = tarfile.TarInfo(f"{package}/bin/nvim")
        info.size = len(data)
        info.mode = 0o755
        archive.addfile(info, io.BytesIO(data))
    return path


def inline_neovim_block():
    lines = INSTALL_SH.read_text().splitlines()
    start = lines.index("    # neovim")
    stop = lines.index("    # z.lua")
    return "\n".join(lines[start:stop]) + "\n"


HARNESS_PRELUDE = """\
#!/usr/bin/env bash
set -u
mode=$1
os=$2
export HOME=$3
note() { printf '=== %s\\n' "$1" >&2; }
info() { printf '[I] %s\\n' "$1" >&2; }
success() { printf '[OK] %s\\n' "$1" >&2; }
error() { printf '[X] %s\\n' "$1" >&2; }
"""


class InstallShSourceTest(unittest.TestCase):
    def setUp(self):
        self.text = INSTALL_SH.read_text()

    def test_inline_simple_installer_is_used(self):
        self.assertIn("nvim_pkg='nvim-linux-x86_64'", self.text)
        self.assertIn("rm -rf nvim-*", self.text)
        self.assertIn("https://github.com/neovim/neovim-releases/releases/download/v0.12.5/$nvim_pkg.tar.gz", self.text)
        self.assertIn("https://github.com/neovim/neovim/releases/download/v0.12.5/$nvim_pkg.tar.gz", self.text)
        self.assertNotIn("install-neovim.sh", self.text)
        self.assertNotIn("nvim_install_failed", self.text)

    def test_external_installer_is_removed(self):
        self.assertFalse((ROOT / "scripts" / "install-neovim.sh").exists())

    def test_neovim_plugin_setup_is_not_conditionally_skipped(self):
        vi_pos = self.text.index('setup_pack "$HOME/.local/bin/vi.sh"')
        ni_pos = self.text.index('setup_pack "$HOME/.local/bin/ni.sh"')
        nv_pos = self.text.index('setup_pack "$HOME/.local/bin/nv.sh"')
        self.assertLess(vi_pos, ni_pos)
        self.assertLess(ni_pos, nv_pos)

    def test_install_sh_has_valid_bash_syntax(self):
        result = subprocess.run(
            [BASH, "-n", str(INSTALL_SH)],
            capture_output=True,
            text=True,
            timeout=30,
        )
        self.assertEqual(result.returncode, 0, result.stderr)


class InlineInstallerBehaviorTest(unittest.TestCase):
    def setUp(self):
        self.workspace = Path(tempfile.mkdtemp(prefix="neo-inline-install-"))
        self.addCleanup(shutil.rmtree, self.workspace, True)
        self.bin = self.workspace / "bin"
        self.bin.mkdir()
        wget = self.bin / "wget"
        wget.write_text(WGET_SHIM)
        wget.chmod(0o755)
        self.home = self.workspace / "home"
        (self.home / ".local").mkdir(parents=True)
        self.urls = self.workspace / "urls.txt"
        self.archive = build_archive(self.workspace / "fixture.tar.gz", "nvim-linux-x86_64")
        self.harness = self.workspace / "harness.sh"
        self.harness.write_text(HARNESS_PRELUDE + inline_neovim_block() + "printf 'CONTINUED\\n'\n")

    def run_block(self, mode="neovim", os_name="linux", fail_download=False):
        environment = os.environ.copy()
        environment.update(
            {
                "PATH": f"{self.bin}{os.pathsep}{environment.get('PATH', '')}",
                "NEO_TEST_ARCHIVE": str(self.archive),
                "NEO_TEST_URLS": str(self.urls),
            }
        )
        if fail_download:
            environment["NEO_TEST_WGET_FAIL"] = "1"
        else:
            environment.pop("NEO_TEST_WGET_FAIL", None)
        return subprocess.run(
            [BASH, str(self.harness), mode, os_name, str(self.home)],
            capture_output=True,
            text=True,
            env=environment,
            timeout=30,
        )

    def target(self):
        return self.home / ".local" / "nvim-linux-x86_64"

    def test_neovim_mode_downloads_and_extracts_release(self):
        result = self.run_block("neovim")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.target() / "bin" / "nvim").is_file())
        self.assertEqual(self.urls.read_text().strip(), X86_URL)
        self.assertFalse((self.home / ".local" / "nvim-linux-x86_64.tar.gz").exists())
        self.assertIn("neovim installed (nvim-linux-x86_64)", result.stderr)
        self.assertNotIn("CONTINUED", result.stdout)

    def test_existing_install_is_kept_in_all_mode(self):
        (self.target() / "bin").mkdir(parents=True)
        marker = self.target() / "marker"
        marker.write_text("old")
        result = self.run_block("all")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("neovim already installed", result.stderr)
        self.assertEqual(marker.read_text(), "old")
        self.assertFalse(self.urls.exists())
        self.assertIn("CONTINUED", result.stdout)

    def test_neovim_mode_replaces_matching_old_directories(self):
        old_target = self.target()
        (old_target / "bin").mkdir(parents=True)
        (old_target / "marker").write_text("old")
        other_old = self.home / ".local" / "nvim-old"
        other_old.mkdir()
        result = self.run_block("neovim")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((old_target / "marker").exists())
        self.assertFalse(other_old.exists())
        self.assertTrue((old_target / "bin" / "nvim").is_file())


class LauncherTest(unittest.TestCase):
    def setUp(self):
        self.workspace = Path(tempfile.mkdtemp(prefix="neo-launcher-"))
        self.addCleanup(shutil.rmtree, self.workspace, True)
        self.home = self.workspace / "home"
        self.toolbin = self.workspace / "toolbin"
        self.toolbin.mkdir(parents=True)
        source = shutil.which("sed")
        if source:
            os.symlink(source, self.toolbin / "sed")

    def install_stub(self, relative, version="0.12.5", announce_self=False):
        path = self.home / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        self_line = "printf 'SELF %s\\n' \"$0\"" if announce_self else ""
        path.write_text(
            textwrap.dedent(
                f"""\
                #!/bin/sh
                if [ "$1" = '--version' ]; then
                  printf 'NVIM v{version}\\n'
                  exit 0
                fi
                # Only the executed candidate reports itself, never the probe.
                {self_line}
                for argument in "$@"; do
                  printf 'ARG %s\\n' "$argument"
                done
                printf 'NOTTYFAST %s\\n' "${{NVIM_NOTTYFAST:-unset}}"
                exit 0
                """
            )
        )
        path.chmod(0o755)
        return path

    def run_launcher(self, arguments, path_dir=None):
        environment = os.environ.copy()
        environment["HOME"] = str(self.home)
        environment["PATH"] = str(path_dir or self.toolbin)
        environment.pop("NVIM_NOTTYFAST", None)
        return subprocess.run(
            [SH, str(LAUNCHER)] + list(arguments),
            capture_output=True,
            text=True,
            env=environment,
            timeout=30,
        )

    def test_forwards_arguments_verbatim_with_cmp_pack(self):
        self.install_stub(".local/nvim-linux-x86_64/bin/nvim")
        result = self.run_launcher(["--", "a file with spaces.txt", "中文.txt"])
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.splitlines()
        self.assertEqual(lines[0], "ARG --cmd")
        self.assertEqual(lines[1], "ARG let g:packs=['cmp']")
        self.assertEqual(lines[2], "ARG --")
        self.assertEqual(lines[3], "ARG a file with spaces.txt")
        self.assertEqual(lines[4], "ARG 中文.txt")
        self.assertIn("NOTTYFAST 1", result.stdout)

    def test_appimage_keeps_priority_over_managed_installs(self):
        appimage = self.install_stub(".local/bin/nvim.appimage", announce_self=True)
        managed = self.install_stub(".local/nvim-linux-arm64/bin/nvim", announce_self=True)
        result = self.run_launcher([])
        self.assertEqual(result.returncode, 0, result.stderr)
        executed = [
            line[len("SELF "):]
            for line in result.stdout.splitlines()
            if line.startswith("SELF ")
        ]
        self.assertTrue(executed, result.stdout)
        self.assertEqual(set(executed), {str(appimage)}, result.stdout)
        self.assertNotIn(str(managed), result.stdout)

    def test_linux_arm64_candidate_is_supported(self):
        self.install_stub(".local/nvim-linux-arm64/bin/nvim")
        result = self.run_launcher([])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("NOTTYFAST 1", result.stdout)

    def test_falls_back_to_path_nvim(self):
        stub = self.install_stub(".local/bin/does-not-exist/bin/nvim")
        on_path = self.toolbin / "nvim"
        shutil.copy(stub, on_path)
        on_path.chmod(0o755)
        result = self.run_launcher([])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_rejects_old_neovim(self):
        self.install_stub(".local/nvim-linux-x86_64/bin/nvim", version="0.11.10")
        result = self.run_launcher([])
        self.assertEqual(result.returncode, 1)
        self.assertIn("0.12 or newer is required", result.stderr)

    def test_rejects_when_no_neovim_exists(self):
        result = self.run_launcher([])
        self.assertEqual(result.returncode, 1)
        self.assertIn("no executable nvim found", result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
