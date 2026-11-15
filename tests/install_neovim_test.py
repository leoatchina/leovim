#!/usr/bin/env python3
"""Exercise scripts/install-neovim.sh and scripts/ni.sh without the network.

The installer tests build real tar.gz archives with the standard library, so
extraction and layout checks are real; only the downloader is replaced by a
PATH shim. The pinned digest of each fixture is injected into a copy of the
script with `sed`-style line rewriting, which keeps production code free of
test-only hooks.

Run from the repository root: python3 tests/install_neovim_test.py
"""
import hashlib
import io
import os
import re
import shutil
import signal
import subprocess
import tarfile
import tempfile
import textwrap
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INSTALLER = ROOT / "scripts" / "install-neovim.sh"
LAUNCHER = ROOT / "scripts" / "ni.sh"
INSTALL_SH = ROOT / "install.sh"

# Resolved before the launcher tests replace PATH with a minimal toolchain.
SH = shutil.which("sh") or "/bin/sh"
# install.sh is bash; its extracted blocks use `[[ ]]` and `==`.
BASH = shutil.which("bash") or "/bin/bash"

VERSION = "0.12.5"

# Pinned digest of the real 0.12.5 assets; only the fixture archives below are
# verified in this test, so the table entry is rewritten per scenario.
GOOD_DIGEST_KEY = "neovim-releases|nvim-linux-x86_64"

PLATFORM_EXPECTATIONS = {
    "macos-arm64": (
        "neovim",
        "nvim-macos-arm64",
        "https://github.com/neovim/neovim/releases/download/v0.12.5/nvim-macos-arm64.tar.gz",
    ),
    "macos-x64": (
        "neovim",
        "nvim-macos-x86_64",
        "https://github.com/neovim/neovim/releases/download/v0.12.5/nvim-macos-x86_64.tar.gz",
    ),
    "linux-arm64": (
        "neovim",
        "nvim-linux-arm64",
        "https://github.com/neovim/neovim/releases/download/v0.12.5/nvim-linux-arm64.tar.gz",
    ),
    "linux-x86_64": (
        "neovim-releases",
        "nvim-linux-x86_64",
        "https://github.com/neovim/neovim-releases/releases/download/v0.12.5/nvim-linux-x86_64.tar.gz",
    ),
}

WGET_SHIM = textwrap.dedent(
    """\
    #!/bin/sh
    # Minimal wget stand-in: understands "wget -q -O <dest> <url>".
    dest=''
    url=''
    while [ "$#" -gt 0 ]; do
      case "$1" in
        -O) dest=$2; shift 2 ;;
        -*) shift ;;
        *) url=$1; shift ;;
      esac
    done
    if [ -n "${NEO_TEST_URLS:-}" ]; then
      printf '%s\\n' "$url" >> "$NEO_TEST_URLS"
    fi
    if [ -n "${NEO_TEST_WGET_FAIL:-}" ]; then
      printf 'wget: simulated network failure\\n' >&2
      exit 4
    fi
    if [ -z "$dest" ]; then
      printf 'wget shim: no output destination\\n' >&2
      exit 2
    fi
    cp "$NEO_TEST_ARCHIVE" "$dest"
    exit 0
    """
)


def nvim_stub(body):
    return textwrap.dedent(body)


GOOD_NVIM = """\
    #!/bin/sh
    printf 'NVIM v0.12.5\\n'
    exit 0
    """

BAD_NVIM = """\
    #!/bin/sh
    printf 'NVIM v0.11.0\\n'
    exit 0
    """

# Fails only when the binary is already installed in its final location, which
# simulates a corrupt replacement that still looked fine inside the workdir.
FINAL_FAILS_NVIM = """\
    #!/bin/sh
    case "$0" in
      */.nvim-install.*) printf 'NVIM v0.12.5\\n' ;;
      *) printf 'NVIM v0.11.0\\n' ;;
    esac
    exit 0
    """


def build_archive(path, package, stub, top=None):
    """Create a real .tar.gz holding <package>/bin/nvim with an executable bit."""
    top = top or package
    data = stub.encode()
    with tarfile.open(path, "w:gz") as archive:
        info = tarfile.TarInfo(f"{top}/bin/nvim")
        info.size = len(data)
        info.mode = 0o755
        archive.addfile(info, io.BytesIO(data))
        directory = tarfile.TarInfo(f"{top}/bin")
        directory.type = tarfile.DIRTYPE
        directory.mode = 0o755
        archive.addfile(directory)
    return path


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest()


def rewrite_digest(source, digest, key=GOOD_DIGEST_KEY, rename_to=None):
    """Return script text with the digest that belongs to `key` replaced.

    The pinned table puts the key and its digest on separate lines, so the
    replacement targets the first 64-hex run after the key.
    """
    lines = source.splitlines(keepends=True)
    key_index = None
    for index, line in enumerate(lines):
        if f"'{key}'" in line:
            key_index = index
            break
    if key_index is None:
        raise AssertionError(f"digest key {key!r} not found in the installer")

    if rename_to:
        lines[key_index] = lines[key_index].replace(key, rename_to)
        return "".join(lines)

    for index in range(key_index, len(lines)):
        if re.search(r"[0-9a-f]{64}", lines[index]):
            lines[index] = re.sub(r"[0-9a-f]{64}", digest, lines[index])
            return "".join(lines)
    raise AssertionError(f"no digest value follows the key {key!r}")


class InstallerTest(unittest.TestCase):
    def setUp(self):
        self.workspace = Path(tempfile.mkdtemp(prefix="neo-install-"))
        self.addCleanup(shutil.rmtree, self.workspace, True)
        self.bin = self.workspace / "bin"
        self.bin.mkdir()
        self.shim = self.bin / "wget"
        self.shim.write_text(WGET_SHIM)
        self.shim.chmod(0o755)
        self.home = self.workspace / "home"
        (self.home / ".local").mkdir(parents=True)
        self.urls = self.workspace / "urls.txt"
        self.archive = build_archive(self.workspace / "good.tar.gz", "nvim-linux-x86_64", GOOD_NVIM)

    def script(self, digest=None, rename_to=None):
        source = INSTALLER.read_text()
        if digest is not None or rename_to is not None:
            source = rewrite_digest(source, digest, rename_to=rename_to)
        target = self.workspace / "install-neovim-under-test.sh"
        target.write_text(source)
        return target

    def run_installer(self, script, platform="linux-x86_64", force=False, extra_env=None, home=None):
        environment = os.environ.copy()
        environment.update(
            {
                "HOME": str(home or self.home),
                "PATH": f"{self.bin}{os.pathsep}{environment.get('PATH', '')}",
                "NEO_TEST_ARCHIVE": str(self.archive),
                "NEO_TEST_URLS": str(self.urls),
            }
        )
        environment.pop("NEO_TEST_WGET_FAIL", None)
        if extra_env:
            environment.update(extra_env)
        command = ["sh", str(script), platform]
        if force:
            command.append("--force")
        return subprocess.run(command, capture_output=True, text=True, env=environment, timeout=60)

    def target(self, package="nvim-linux-x86_64", home=None):
        return (home or self.home) / ".local" / package

    def leftover_workdirs(self, home=None):
        return sorted(((home or self.home) / ".local").glob(".nvim-install.*"))

    def test_fresh_install(self):
        result = self.run_installer(self.script(digest=sha256_of(self.archive)))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.target() / "bin" / "nvim").is_file())
        self.assertIn("neovim installed (nvim-linux-x86_64)", result.stderr)
        self.assertNotIn("previous installation kept at", result.stderr)
        self.assertEqual(self.leftover_workdirs(), [])

    def test_skip_when_already_installed(self):
        (self.target() / "bin").mkdir(parents=True)
        marker = self.target() / "marker"
        marker.write_text("old")
        result = self.run_installer(self.script(digest=sha256_of(self.archive)))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("neovim already installed", result.stderr)
        self.assertEqual(marker.read_text(), "old")
        self.assertFalse(self.urls.exists(), "no download should be attempted")

    def test_force_upgrade_keeps_backup(self):
        (self.target() / "bin").mkdir(parents=True)
        (self.target() / "marker").write_text("old")
        result = self.run_installer(self.script(digest=sha256_of(self.archive)), force=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.target() / "bin" / "nvim").is_file())
        backups = sorted((self.home / ".local").glob("nvim-linux-x86_64.bak.*"))
        self.assertEqual(len(backups), 1)
        self.assertEqual((backups[0] / "marker").read_text(), "old")
        self.assertIn("previous installation kept at", result.stderr)

    def test_download_failure_keeps_previous_install(self):
        (self.target() / "bin").mkdir(parents=True)
        (self.target() / "marker").write_text("old")
        result = self.run_installer(
            self.script(digest=sha256_of(self.archive)),
            force=True,
            extra_env={"NEO_TEST_WGET_FAIL": "1"},
        )
        self.assertEqual(result.returncode, 1)
        self.assertIn("download failed", result.stderr)
        self.assertEqual((self.target() / "marker").read_text(), "old")
        self.assertEqual(self.leftover_workdirs(), [])

    def test_checksum_mismatch_rejects_before_extracting(self):
        result = self.run_installer(self.script(digest="f" * 64))
        self.assertEqual(result.returncode, 1)
        self.assertIn("checksum mismatch", result.stderr)
        self.assertIn(f"expected: {'f' * 64}", result.stderr)
        self.assertIn(f"actual:   {sha256_of(self.archive)}", result.stderr)
        self.assertFalse(self.target().exists())
        leftovers = self.leftover_workdirs()
        self.assertEqual(len(leftovers), 1, "the download should be kept for inspection")
        self.assertTrue((leftovers[0] / "nvim-linux-x86_64.tar.gz").is_file())

    def test_missing_digest_entry_is_reported_separately(self):
        script = self.script(digest=None, rename_to="neovim|nvim-linux-unknown")
        result = self.run_installer(script)
        self.assertEqual(result.returncode, 1)
        self.assertIn("no pinned checksum", result.stderr)
        self.assertNotIn("checksum mismatch", result.stderr)
        self.assertFalse(self.target().exists())
        self.assertEqual(self.leftover_workdirs(), [])

    def test_extract_failure_cleans_up(self):
        broken = self.workspace / "broken.tar.gz"
        broken.write_bytes(b"this is not a tarball\n")
        self.archive = broken
        result = self.run_installer(self.script(digest=sha256_of(broken)))
        self.assertEqual(result.returncode, 1)
        self.assertIn("cannot extract", result.stderr)
        self.assertFalse(self.target().exists())
        self.assertEqual(self.leftover_workdirs(), [])

    def test_version_mismatch_aborts(self):
        wrong = build_archive(self.workspace / "wrong.tar.gz", "nvim-linux-x86_64", BAD_NVIM)
        self.archive = wrong
        result = self.run_installer(self.script(digest=sha256_of(wrong)))
        self.assertEqual(result.returncode, 1)
        self.assertIn(f"does not report NVIM v{VERSION}", result.stderr)
        self.assertFalse(self.target().exists())
        self.assertEqual(self.leftover_workdirs(), [])

    def test_replace_failure_restores_previous_install(self):
        (self.target() / "bin").mkdir(parents=True)
        (self.target() / "marker").write_text("old")
        corrupt = build_archive(self.workspace / "corrupt.tar.gz", "nvim-linux-x86_64", FINAL_FAILS_NVIM)
        self.archive = corrupt
        result = self.run_installer(self.script(digest=sha256_of(corrupt)), force=True)
        self.assertEqual(result.returncode, 1)
        self.assertIn("verification failed for", result.stderr)
        self.assertIn("restored the previous Neovim", result.stderr)
        self.assertEqual((self.target() / "marker").read_text(), "old")
        self.assertEqual(self.leftover_workdirs(), [])
        self.assertEqual(sorted((self.home / ".local").glob("nvim-linux-x86_64.bak.*")), [])

    def test_home_with_spaces(self):
        spaced = self.workspace / "home with spaces"
        (spaced / ".local").mkdir(parents=True)
        result = self.run_installer(self.script(digest=sha256_of(self.archive)), home=spaced)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.target(home=spaced) / "bin" / "nvim").is_file())
        self.assertEqual(self.leftover_workdirs(home=spaced), [])

    def test_interrupt_rolls_back(self):
        (self.target() / "bin").mkdir(parents=True)
        (self.target() / "marker").write_text("old")
        slow = self.workspace / "slowbin"
        slow.mkdir()
        slow_wget = slow / "wget"
        slow_wget.write_text(
            textwrap.dedent(
                """\
                #!/bin/sh
                printf 'started\n' > "$NEO_TEST_STARTED"
                exec sleep 30
                """
            )
        )
        slow_wget.chmod(0o755)
        started = self.workspace / "started.txt"
        environment = os.environ.copy()
        environment.update(
            {
                "HOME": str(self.home),
                "PATH": f"{slow}{os.pathsep}{environment.get('PATH', '')}",
                "NEO_TEST_ARCHIVE": str(self.archive),
                "NEO_TEST_URLS": str(self.urls),
                "NEO_TEST_STARTED": str(started),
            }
        )
        process = subprocess.Popen(
            ["sh", str(self.script(digest=sha256_of(self.archive))), "linux-x86_64", "--force"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=environment,
            start_new_session=True,
        )
        deadline = time.time() + 20
        while not started.exists() and time.time() < deadline:
            time.sleep(0.05)
        self.assertTrue(started.exists(), "the download never started")
        os.killpg(os.getpgid(process.pid), signal.SIGTERM)
        _, stderr = process.communicate(timeout=30)
        self.assertEqual(process.returncode, 1, stderr)
        self.assertIn("rolling back", stderr)
        self.assertEqual((self.target() / "marker").read_text(), "old")
        self.assertEqual(self.leftover_workdirs(), [])
        self.assertEqual(sorted((self.home / ".local").glob("nvim-linux-x86_64.bak.*")), [])

    def test_platform_asset_and_repository_mapping(self):
        script = self.script(digest=sha256_of(self.archive))
        for platform, (repository, package, url) in PLATFORM_EXPECTATIONS.items():
            with self.subTest(platform=platform):
                if self.urls.exists():
                    self.urls.unlink()
                result = self.run_installer(
                    script, platform=platform, extra_env={"NEO_TEST_WGET_FAIL": "1"}
                )
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertEqual(self.urls.read_text().strip(), url)
                self.assertIn(package, url)
                self.assertIn(repository, url)

    def test_unknown_platform_is_a_usage_error(self):
        result = self.run_installer(self.script(digest=sha256_of(self.archive)), platform="solaris-sparc")
        self.assertEqual(result.returncode, 2)
        self.assertIn("unknown argument", result.stderr)


class InstallShWiringTest(unittest.TestCase):
    def setUp(self):
        self.text = INSTALL_SH.read_text()

    def test_delegates_to_the_verifying_installer(self):
        self.assertIn('scripts/install-neovim.sh" "$nvim_platform"', self.text)
        self.assertIn("nvim_install_failed", self.text)

    def test_never_wipes_every_neovim_directory(self):
        self.assertNotIn("rm -rf nvim-*", self.text)

    def test_version_is_not_duplicated_in_urls(self):
        self.assertNotIn("v0.12.5", self.text)

    def test_failure_skips_the_neovim_plugins(self):
        self.assertIn("skipped neovim plugin setup because neovim installation failed", self.text)
        guard = self.text.index("if [ -z \"$nvim_install_failed\" ]; then")
        ni_sh = self.text.index('setup_pack "$HOME/.local/bin/ni.sh"')
        self.assertLess(guard, ni_sh)


def slice_install_sh(start_line, stop_line):
    """Return install.sh lines from `start_line` through the first `stop_line`."""

    lines = INSTALL_SH.read_text().splitlines()
    try:
        start = lines.index(start_line)
    except ValueError:
        raise AssertionError(
            f"marker {start_line!r} not found in install.sh"
        ) from None
    for index in range(start, len(lines)):
        if lines[index] == stop_line:
            return "\n".join(lines[start:index + 1])
    raise AssertionError(f"closing {stop_line!r} not found after {start_line!r}")


# The two regions above are extracted verbatim and executed against a stub
# installer, so the failure policy is proven by behaviour instead of text match.
NEOVIM_BLOCK = slice_install_sh("    # neovim", "    fi")
PLUGINS_BLOCK = slice_install_sh(
    "############################### install plugins ##################################",
    "fi",
)

HARNESS_PRELUDE = """\
#!/usr/bin/env bash
set -u
APP_PATH=$1
mode=$2
os=${3:-linux}
installplug='yes'
nvim_install_failed=''
export HOME=$4
export PLUGIN_LOG=$5
note() { printf '=== %s\\n' "$1" >&2; }
info() { printf '[I] %s\\n' "$1" >&2; }
success() { printf '[OK] %s\\n' "$1" >&2; }
error() { printf '[X] %s\\n' "$1" >&2; }
# Stands in for the real helper so plugin steps are recorded, not executed.
setup_pack() { printf '%s\\n' "$1" >> "$PLUGIN_LOG"; }
"""

STUB_INSTALLER_OK = """\
#!/bin/sh
printf '%s\\n' "$*" >> "$STUB_LOG"
exit 0
"""

STUB_INSTALLER_FAIL = """\
#!/bin/sh
printf '%s\\n' "$*" >> "$STUB_LOG"
exit 1
"""


class InstallShBehaviorTest(unittest.TestCase):
    """Run install.sh's real neovim block and plugin guard against stubs."""

    def setUp(self):
        self.workspace = Path(tempfile.mkdtemp(prefix="neo-wiring-"))
        self.addCleanup(shutil.rmtree, self.workspace, True)
        self.app = self.workspace / "app"
        (self.app / "scripts").mkdir(parents=True)
        self.home = self.workspace / "home"
        (self.home / ".local" / "bin").mkdir(parents=True)
        (self.home / ".vimrc.opt").write_text('" opt\n')
        self.plugin_log = self.workspace / "plugins.txt"
        self.stub_log = self.workspace / "installer.txt"
        self.harness = self.workspace / "harness.sh"
        self.harness.write_text(HARNESS_PRELUDE + NEOVIM_BLOCK + "\n" + PLUGINS_BLOCK +
                                "\nprintf 'CONTINUED\\n'\n")

    def run_install_sh(self, mode, installer_body):
        installer = self.app / "scripts" / "install-neovim.sh"
        installer.write_text(installer_body)
        environment = os.environ.copy()
        environment["STUB_LOG"] = str(self.stub_log)
        return subprocess.run(
            [BASH, str(self.harness), str(self.app), mode, "linux",
             str(self.home), str(self.plugin_log)],
            capture_output=True, text=True, env=environment, timeout=60,
        )

    def plugins(self):
        if not self.plugin_log.exists():
            return []
        return self.plugin_log.read_text().split()

    def test_neovim_mode_failure_exits_nonzero(self):
        result = self.run_install_sh("neovim", STUB_INSTALLER_FAIL)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("neovim installation failed", result.stderr)
        self.assertNotIn("CONTINUED", result.stdout)
        self.assertEqual(self.plugins(), [], "plugin setup must not run in neovim mode")
        self.assertIn("--force", self.stub_log.read_text(),
                      "mode=neovim must force a reinstall")

    def test_neovim_mode_success_exits_zero(self):
        result = self.run_install_sh("neovim", STUB_INSTALLER_OK)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("neovim installation failed", result.stderr)
        self.assertNotIn("CONTINUED", result.stdout)
        self.assertEqual(self.plugins(), [])

    def test_all_mode_failure_continues_without_neovim_plugins(self):
        result = self.run_install_sh("all", STUB_INSTALLER_FAIL)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("neovim installation failed", result.stderr)
        self.assertIn("skipped neovim plugin setup because neovim installation failed",
                      result.stderr)
        self.assertIn("CONTINUED", result.stdout)
        recorded = self.plugins()
        self.assertIn("vi.sh", [Path(item).name for item in recorded])
        self.assertNotIn("ni.sh", [Path(item).name for item in recorded])
        self.assertNotIn("nv.sh", [Path(item).name for item in recorded])
        self.assertNotIn("--force", self.stub_log.read_text(),
                         "all/basic must not force-reinstall")
        self.assertNotIn("[OK] neovim", result.stderr + result.stdout)

    def test_all_mode_success_runs_neovim_plugins(self):
        result = self.run_install_sh("all", STUB_INSTALLER_OK)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("neovim installation failed", result.stderr)
        names = [Path(item).name for item in self.plugins()]
        self.assertIn("ni.sh", names)
        self.assertIn("nv.sh", names)
class LauncherTest(unittest.TestCase):
    def setUp(self):
        self.workspace = Path(tempfile.mkdtemp(prefix="neo-launcher-"))
        self.addCleanup(shutil.rmtree, self.workspace, True)
        self.home = self.workspace / "home"
        self.toolbin = self.workspace / "toolbin"
        self.toolbin.mkdir(parents=True)
        for tool in ("sed",):
            source = shutil.which(tool)
            if source:
                os.symlink(source, self.toolbin / tool)

    def install_stub(self, relative, version="0.12.5", announce_self=False):
        path = self.home / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        # announce_self reports which candidate the launcher really executed.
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
            timeout=60,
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
        # Both candidates exist; only the appimage may be invoked.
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
        (self.home / ".local/bin/nvim.appimage").unlink(missing_ok=True)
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
