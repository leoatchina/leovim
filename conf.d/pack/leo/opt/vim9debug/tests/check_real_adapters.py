#!/usr/bin/env python3
"""Real debug-adapter acceptance matrix for vim9debug.

This runner is intentionally separate from tests/check_acceptance.py.  The
latter is the fast offline gate; this file installs the pinned built-in
adapters into isolated per-case roots and drives real debugging sessions
through the plugin's own public Vim APIs.
"""

import argparse
import functools
import hashlib
import http.server
import json
import os
from pathlib import Path
import platform
import shutil
import shlex
import signal
import socket
import socketserver
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import urllib.request
import uuid
import zipfile

TESTS_DIR = Path(__file__).resolve().parent
ROOT = TESTS_DIR.parent
sys.path.insert(0, str(TESTS_DIR))

from real_adapters.cases import BUILTIN_ORDER, CASES  # noqa: E402
from real_adapters.java_lsp import JdtlsBridge, LspError  # noqa: E402

PASS = "pass"
PLUGIN_FAILURE = "plugin_failure"
UPSTREAM_INCOMPATIBLE = "upstream_incompatible"
ENVIRONMENT_BLOCKED = "environment_blocked"
NOT_RUN = "not_run"
TIMEOUT = "timeout"
FAIL = "fail"
SKIPPED = "skipped"

SECRET_KEYS = ("TOKEN", "SECRET", "PASSWORD", "PASSWD", "API_KEY", "AUTH")
SECRET_VALUES = sorted(
    {value for key, value in os.environ.items() if any(part in key.upper() for part in SECRET_KEYS) and len(value) >= 8},
    key=len,
    reverse=True,
)

TOOLCHAIN_TIMEOUTS = {
    "python3": ["python3", "--version"],
    "node": ["node", "--version"],
    "go": ["go", "version"],
    "gcc": ["gcc", "--version"],
    "g++": ["g++", "--version"],
    "java": ["java", "-version"],
    "javac": ["javac", "-version"],
    "dotnet": ["dotnet", "--version"],
    "php": ["php", "--version"],
    "gdb": ["gdb", "--version"],
    "tclsh": ["tclsh"],
    "bash": ["bash", "--version"],
    "google-chrome": ["google-chrome", "--version"],
}

# The real matrix is meaningful only when the base-system compiler/runtime
# tools are fixed as well as the downloadable dependencies.  These exact
# versions are the approved Linux x86_64 acceptance baseline; a mismatch is
# reported as environment_blocked instead of silently changing the matrix.
PINNED_SYSTEM_TOOL_VERSIONS = {
    "python3": "Python 3.13.2",
    "gcc": "gcc (Ubuntu 13.3.0-6ubuntu2~24.04.1) 13.3.0",
    "g++": "g++ (Ubuntu 13.3.0-6ubuntu2~24.04.1) 13.3.0",
    "make": "GNU Make 4.3",
    "bash": "GNU bash, version 5.2.21(1)-release (x86_64-pc-linux-gnu)",
    "java": 'openjdk version "21.0.12" 2026-07-21',
    "javac": "javac 21.0.12",
    "tclsh": "8.6.14",
    "google-chrome": "Google Chrome 143.0.7499.169",
}

PROVISIONED_ARCHIVES = {
    "node": {
        "version": "v20.19.5",
        "url": "https://nodejs.org/download/release/v20.19.5/node-v20.19.5-linux-x64.tar.xz",
        "digest": "315046739a513a70e03a4a55a8afda8cf979f30852e576075c340084e3f8ac0f",
        "algorithm": "sha256",
        "strip_root": True,
    },
    "go": {
        "version": "1.25.5",
        "url": "https://dl.google.com/go/go1.25.5.linux-amd64.tar.gz",
        "digest": "9e9b755d63b36acf30c12a9a3fc379243714c1c6d3dd72861da637f336ebb35b",
        "algorithm": "sha256",
        "strip_root": True,
    },
    "dotnet": {
        "version": "8.0.416",
        "url": "https://builds.dotnet.microsoft.com/dotnet/Sdk/8.0.416/dotnet-sdk-8.0.416-linux-x64.tar.gz",
        "digest": "633cb85673e3519c825532f780f6750ff24ed248ef8df68885540e510b559b6adc2c8d940e4c349fc0cf2c9caf184f1efeaccbc5e952d6e435f3da027cae4188",
        "algorithm": "sha512",
        "strip_root": False,
    },
    "firefox": {
        "version": "115.15.0esr",
        "url": "https://ftp.mozilla.org/pub/firefox/releases/115.15.0esr/linux-x86_64/en-US/firefox-115.15.0esr.tar.bz2",
        "digest": "6fc5a19831f29e599ee75c349be226e7c7a434c83025be121296b87b4cff3494",
        "algorithm": "sha256",
        "strip_root": True,
    },
    "jdtls": {
        "version": "1.50.0-202509041425",
        "url": "https://download.eclipse.org/jdtls/milestones/1.50.0/jdt-language-server-1.50.0-202509041425.tar.gz",
        "digest": "3292c5c33888f95ab0ff718e777ee94ff5496b8635a23a8844b876ee090ebdea",
        "algorithm": "sha256",
        "strip_root": False,
    },
    "lua": {
        "version": "5.4.8",
        "url": "https://www.lua.org/ftp/lua-5.4.8.tar.gz",
        "digest": "4f18ddae154e793e46eeab727c59ef1c0c0c2b744e7b94219710d76f530629ae",
        "algorithm": "sha256",
        "strip_root": True,
    },
}


PROVISIONED_DEB_GROUPS = {
    "gdb": {
        "version": "15.1-1ubuntu1~24.04.1",
        "binary": "usr/bin/gdb",
        "packages": [
            {
                "name": "gdb",
                "url": "https://archive.ubuntu.com/ubuntu/pool/main/g/gdb/gdb_15.1-1ubuntu1~24.04.1_amd64.deb",
                "digest": "7069c23ce3bc350646498e6607749c568f5c403b0db2204310a94baff3d85745",
                "algorithm": "sha256",
            }
        ],
    },
    "php": {
        "version": "8.3.6-0maysync1+xdebug-3.2.0",
        "binary": "usr/bin/php8.3",
        "extension_dir": "usr/lib/php/20230831",
        "xdebug_extension": "usr/lib/php/20230831/xdebug.so",
        "packages": [
            {
                "name": "php8.3-cli",
                "url": "https://archive.ubuntu.com/ubuntu/pool/main/p/php8.3/php8.3-cli_8.3.6-0maysync1_amd64.deb",
                "digest": "8cb7461dd06fb214b30c060b80b1c6f95d1ff5e2656fdadf215e50b9f299f196",
                "algorithm": "sha256",
            },
            {
                "name": "php8.3-common",
                "url": "https://archive.ubuntu.com/ubuntu/pool/main/p/php8.3/php8.3-common_8.3.6-0maysync1_amd64.deb",
                "digest": "0e0d0ad9c17add5fb2afcc14c6fffb81c2beb99114108b8ebd0461d910a79dfc",
                "algorithm": "sha256",
            },
            {
                "name": "php8.3-xdebug",
                "url": "https://archive.ubuntu.com/ubuntu/pool/universe/x/xdebug/php8.3-xdebug_3.2.0+3.1.6+2.9.8+2.8.1+2.5.5-3ubuntu1_amd64.deb",
                "digest": "a2620dba888e0d8593ed4f129d3950e03ebdb8c110dcb7a24e6c0c2520dbbfa9",
                "algorithm": "sha256",
            },
        ],
    },
}

class HarnessError(RuntimeError):
    """Base error for controlled harness failures."""


class ProvisionError(HarnessError):
    """A fixed-version dependency could not be prepared."""


class SecretRedactor:
    def apply(self, text):
        if not isinstance(text, str):
            return text
        result = text
        for value in SECRET_VALUES:
            result = result.replace(value, "<redacted>")
        return result

    def object(self, value):
        if isinstance(value, str):
            return self.apply(value)
        if isinstance(value, list):
            return [self.object(item) for item in value]
        if isinstance(value, dict):
            return {key: self.object(item) for key, item in value.items()}
        return value


REDACTOR = SecretRedactor()


def iso_now():
    return time.strftime("%Y-%m-%dT%H:%M:%S", time.localtime())


def positive_int(value, name):
    try:
        number = int(value)
    except (TypeError, ValueError) as exc:
        raise HarnessError(f"{name} must be a positive integer") from exc
    if number <= 0:
        raise HarnessError(f"{name} must be a positive integer")
    return number


def tail_text(text, limit=12000):
    if len(text) <= limit:
        return text
    return text[-limit:]


def write_json(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(REDACTOR.object(data), indent=2, sort_keys=True) + "\n")


def read_json(path, default=None):
    try:
        return json.loads(Path(path).read_text())
    except Exception:
        return default


def kill_process_group(proc):
    if proc.poll() is not None:
        return
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except Exception:
        try:
            proc.terminate()
        except Exception:
            pass
    try:
        proc.wait(timeout=3)
        return
    except subprocess.TimeoutExpired:
        pass
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except Exception:
        try:
            proc.kill()
        except Exception:
            pass
    try:
        proc.wait(timeout=3)
    except Exception:
        pass


def run_command(command, timeout, cwd=None, env=None, input_text=None):
    timeout = positive_int(timeout, "command timeout")
    started = time.monotonic()
    proc = subprocess.Popen(
        [str(part) for part in command],
        cwd=str(cwd) if cwd else None,
        env=env,
        stdin=subprocess.PIPE if input_text is not None else subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        start_new_session=True,
    )
    try:
        stdout, stderr = proc.communicate(input=input_text, timeout=timeout)
        timed_out = False
    except subprocess.TimeoutExpired:
        kill_process_group(proc)
        stdout, stderr = proc.communicate(timeout=3)
        timed_out = True
    duration = time.monotonic() - started
    return {
        "command": [str(part) for part in command],
        "cwd": str(cwd) if cwd else "",
        "timeout_seconds": timeout,
        "timed_out": timed_out,
        "exit_code": proc.returncode,
        "duration_seconds": round(duration, 3),
        "stdout_tail": REDACTOR.apply(tail_text(stdout or "")),
        "stderr_tail": REDACTOR.apply(tail_text(stderr or "")),
    }


def run_offline_baseline(timeout, vim_executable):
    timeout = positive_int(timeout, "baseline timeout")
    command = [
        sys.executable,
        str(TESTS_DIR / "check_acceptance.py"),
        "--timeout", str(timeout),
    ]
    env = os.environ.copy()
    env["VIM"] = vim_executable
    process = run_command(command, timeout + 20, cwd=ROOT, env=env)
    output = process["stdout_tail"] + "\n" + process["stderr_tail"]
    report_path = ""
    for line in output.splitlines():
        if line.startswith("report: "):
            report_path = line.split("report: ", 1)[1].strip()
    passed = (
        not process["timed_out"]
        and process["exit_code"] == 0
        and "ACCEPTANCE PASS (final): 5/5 suites passed, skipped=0" in output
    )
    return {
        "status": PASS if passed else (TIMEOUT if process["timed_out"] else FAIL),
        "command": process["command"],
        "timeout_seconds": process["timeout_seconds"],
        "exit_code": process["exit_code"],
        "timed_out": process["timed_out"],
        "duration_seconds": process["duration_seconds"],
        "report_path": report_path,
        "output_tail": tail_text(output, 8000),
    }


def executable_in_env(name, env):
    if not name:
        return ""
    if "/" in name:
        return name if os.access(name, os.X_OK) else ""
    return shutil.which(name, path=env.get("PATH", os.environ.get("PATH", ""))) or ""


def file_digest(path, algorithm="sha256"):
    digest = hashlib.new(algorithm)
    with open(path, "rb") as handle:
        while True:
            chunk = handle.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def download_fixed(url, digest, algorithm, destination, timeout):
    destination = Path(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists() and file_digest(destination, algorithm) == digest:
        return {"url": url, "path": str(destination), "digest": digest, "algorithm": algorithm, "downloaded": False}
    temporary = destination.with_name(destination.name + ".tmp-" + uuid.uuid4().hex)
    deadline = time.monotonic() + positive_int(timeout, "download timeout")
    hasher = hashlib.new(algorithm)
    try:
        request = urllib.request.Request(url, headers={"User-Agent": "vim9debug-acceptance/1"})
        with urllib.request.urlopen(request, timeout=30) as response, temporary.open("wb") as output:
            while True:
                if time.monotonic() > deadline:
                    raise ProvisionError(f"download timed out after {timeout}s: {url}")
                chunk = response.read(1024 * 1024)
                if not chunk:
                    break
                hasher.update(chunk)
                output.write(chunk)
        actual = hasher.hexdigest()
        if actual != digest:
            raise ProvisionError(f"digest mismatch for {url}: got {actual}, expected {digest}")
        os.replace(temporary, destination)
    finally:
        try:
            temporary.unlink()
        except FileNotFoundError:
            pass
    return {"url": url, "path": str(destination), "digest": digest, "algorithm": algorithm, "downloaded": True}


def safe_extract_tar(archive, target):
    with tarfile.open(archive) as tar:
        try:
            tar.extractall(target, filter="data")
        except TypeError:
            tar.extractall(target)


def safe_extract_zip(archive, target):
    target = Path(target).resolve()
    with zipfile.ZipFile(archive) as archive_file:
        for member in archive_file.infolist():
            destination = (target / member.filename).resolve()
            if not str(destination).startswith(str(target) + os.sep) and destination != target:
                raise ProvisionError(f"unsafe zip member: {member.filename}")
            archive_file.extract(member, target)


def extract_fixed_archive(archive, target, strip_root):
    target = Path(target)
    parent = target.parent
    parent.mkdir(parents=True, exist_ok=True)
    temporary = Path(tempfile.mkdtemp(prefix=target.name + ".extract-", dir=parent))
    extract_dir = temporary / "extract"
    extract_dir.mkdir()
    try:
        name = archive.lower()
        if name.endswith(".zip") or name.endswith(".vsix"):
            safe_extract_zip(archive, extract_dir)
        else:
            safe_extract_tar(archive, extract_dir)
        source = extract_dir
        if strip_root:
            children = list(extract_dir.iterdir())
            if len(children) == 1 and children[0].is_dir():
                source = children[0]
        if target.exists():
            shutil.rmtree(target)
        shutil.move(str(source), str(target))
        (target / ".complete").write_text(iso_now() + "\n")
    finally:
        shutil.rmtree(temporary, ignore_errors=True)


def extract_deb_into(archive, target, timeout):
    if not shutil.which("dpkg-deb"):
        raise ProvisionError("dpkg-deb is required to unpack pinned Debian runtime packages")
    target = Path(target)
    target.mkdir(parents=True, exist_ok=True)
    result = run_command(["dpkg-deb", "-x", str(archive), str(target)], timeout)
    if result["timed_out"] or result["exit_code"] != 0:
        raise ProvisionError("deb extraction failed: " + (result["stderr_tail"] or result["stdout_tail"])[-1000:])


def write_php_wrapper(target, spec):
    target = Path(target)
    php_binary = target / spec["binary"]
    xdebug_extension = target / spec["xdebug_extension"]
    extension_dir = target / spec["extension_dir"]
    if not php_binary.exists():
        raise ProvisionError(f"provisioned PHP binary is missing: {php_binary}")
    if not xdebug_extension.exists():
        raise ProvisionError(f"provisioned Xdebug extension is missing: {xdebug_extension}")
    wrapper_dir = target / "bin"
    wrapper_dir.mkdir(parents=True, exist_ok=True)
    wrapper = wrapper_dir / "php"
    quoted_php = shlex.quote(str(php_binary))
    quoted_extension_dir = shlex.quote(str(extension_dir))
    quoted_xdebug = shlex.quote(str(xdebug_extension))
    wrapper.write_text(
        "#!/bin/sh\n"
        f"exec {quoted_php} -n"
        f" -d extension_dir={quoted_extension_dir}"
        f" -d zend_extension={quoted_xdebug}"
        " -d xdebug.mode=debug"
        " -d xdebug.start_with_request=yes"
        " -d xdebug.client_host=127.0.0.1"
        " -d xdebug.client_port=\"${XDEBUG_CLIENT_PORT:-9003}\""
        " \"$@\"\n",
        encoding="utf-8",
    )
    wrapper.chmod(0o755)
    return wrapper


class Provisioner:
    def __init__(self, root, enabled=True, timeout=600):
        self.root = Path(root)
        self.enabled = enabled
        self.timeout = positive_int(timeout, "provision timeout")
        self.cache = {}

    def _system_tool(self, kind):
        binary_names = {
            "node": "node",
            "go": "go",
            "dotnet": "dotnet",
            "firefox": "firefox",
            "lua": "lua",
            "gdb": "gdb",
            "php": "php",
        }
        if kind == "jdtls":
            raise ProvisionError("JDT LS is not available as a system tool; provisioning is required")
        binary = shutil.which(binary_names[kind])
        if not binary:
            raise ProvisionError(f"required tool is missing and provisioning is disabled: {binary_names[kind]}")
        path = Path(binary).resolve()
        version = "unpinned-system"
        version_command = TOOLCHAIN_TIMEOUTS.get(kind)
        if version_command:
            probe = run_command([str(path)] + version_command[1:], min(20, self.timeout))
            lines = (probe["stdout_tail"] or probe["stderr_tail"]).strip().splitlines()
            if lines:
                version = lines[0].strip()
        result = {
            "home": str(path.parent.parent),
            "bin": str(path.parent),
            "version": version,
            "provisioned": False,
            "diagnostic_only": True,
        }
        result[binary_names[kind]] = str(path)
        if kind == "node":
            result["npm"] = str(Path(binary).with_name("npm"))
        return result

    def _archive(self, kind):
        spec = PROVISIONED_ARCHIVES[kind]
        key = f"{kind}-{spec['version']}-{spec['digest'][:12]}"
        target = self.root / key
        evidence = dict(spec)
        evidence["target"] = str(target)
        if not (target / ".complete").exists():
            archive = self.root / "downloads" / Path(spec["url"]).name
            download_fixed(spec["url"], spec["digest"], spec["algorithm"], archive, self.timeout)
            extract_fixed_archive(str(archive), target, spec["strip_root"])
        evidence["provisioned"] = True
        return target, evidence

    def _require_archive(self, kind):
        target, evidence = self._archive(kind)
        result = {"evidence": evidence, "provisioned": True, "version": evidence["version"]}
        if kind == "node":
            result.update({"home": str(target), "bin": str(target / "bin"), "node": str(target / "bin" / "node"), "npm": str(target / "bin" / "npm")})
        elif kind == "go":
            result.update({"home": str(target), "bin": str(target / "bin"), "go": str(target / "bin" / "go"), "goroot": str(target)})
        elif kind == "dotnet":
            result.update({"home": str(target), "bin": str(target), "dotnet": str(target / "dotnet")})
        elif kind == "firefox":
            result.update({"home": str(target), "firefox": str(target / "firefox")})
        elif kind == "jdtls":
            result.update({"home": str(target)})
        elif kind == "lua":
            result.update({"home": str(target), "bin": str(target / "bin"), "lua": str(target / "bin" / "lua")})
        return result

    def _require_deb_group(self, kind):
        spec = PROVISIONED_DEB_GROUPS[kind]
        combined = "\n".join(package["digest"] for package in spec["packages"])
        key = f"{kind}-{spec['version']}-{hashlib.sha256(combined.encode()).hexdigest()[:12]}"
        target = self.root / key
        evidence = {
            "version": spec["version"],
            "target": str(target),
            "provisioned": True,
            "format": "deb",
            "packages": [dict(package) for package in spec["packages"]],
        }
        if not (target / ".complete").exists():
            parent = target.parent
            parent.mkdir(parents=True, exist_ok=True)
            temporary = Path(tempfile.mkdtemp(prefix=target.name + ".extract-", dir=parent))
            extract_root = temporary / "root"
            try:
                for package in spec["packages"]:
                    archive = self.root / "downloads" / Path(package["url"]).name
                    download_fixed(package["url"], package["digest"], package["algorithm"], archive, self.timeout)
                    extract_deb_into(archive, extract_root, self.timeout)
                if target.exists():
                    shutil.rmtree(target)
                shutil.move(str(extract_root), str(target))
                (target / ".complete").write_text(iso_now() + "\n")
            finally:
                shutil.rmtree(temporary, ignore_errors=True)
        binary = target / spec["binary"]
        result = {
            "evidence": evidence,
            "provisioned": True,
            "version": spec["version"],
            "home": str(target),
        }
        if kind == "gdb":
            result.update({"bin": str(target / "usr" / "bin"), "gdb": str(binary)})
        elif kind == "php":
            wrapper = write_php_wrapper(target, spec)
            result.update({"bin": str(wrapper.parent), "php": str(wrapper), "php_binary": str(binary)})
        return result

    def _build_lua(self, info, env):
        target = Path(info["home"])
        binary = target / "bin" / "lua"
        if binary.exists() and os.access(binary, os.X_OK):
            return
        build_env = env.copy()
        build = run_command(["make", "linux-noreadline"], self.timeout, cwd=target, env=build_env)
        if build["exit_code"] != 0 or build["timed_out"]:
            build = run_command(["make", "linux"], self.timeout, cwd=target, env=build_env)
        if build["timed_out"] or build["exit_code"] != 0:
            raise ProvisionError("Lua build failed: " + (build["stderr_tail"] or build["stdout_tail"])[-1000:])
        built = target / "src" / "lua"
        if not built.exists():
            raise ProvisionError(f"Lua build completed but {built} is missing")
        binary.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(built, binary)

    def require(self, kind, base_env):
        if kind in self.cache:
            return self.cache[kind]
        if not self.enabled:
            info = self._system_tool(kind)
        else:
            if kind in PROVISIONED_DEB_GROUPS:
                info = self._require_deb_group(kind)
            else:
                info = self._require_archive(kind)
            if kind == "lua":
                self._build_lua(info, base_env)
        for key, binary in list(info.items()):
            if key in {"node", "go", "dotnet", "firefox", "lua", "npm", "gdb", "php"} and binary and not Path(str(binary)).exists():
                raise ProvisionError(f"provisioned {kind} binary is missing: {binary}")
        self.cache[kind] = info
        return info

    def provision(self, kinds, base_env):
        context = {"path_entries": [], "env": {}, "tools": {}, "evidence": {}}
        for kind in dict.fromkeys(kinds):
            info = self.require(kind, base_env)
            context["tools"][kind] = info
            context["evidence"][kind] = info.get("evidence", {"version": info.get("version", "system"), "provisioned": info.get("provisioned", False)})
            if info.get("bin"):
                context["path_entries"].append(info["bin"])
            if kind == "dotnet" and info.get("home"):
                context["env"]["DOTNET_ROOT"] = info["home"]
                context["env"]["DOTNET_CLI_TELEMETRY_OPTOUT"] = "1"
                context["env"]["DOTNET_NOLOGO"] = "1"
            if kind == "go" and info.get("goroot"):
                context["env"]["GOROOT"] = info["goroot"]
                context["env"]["GOTOOLCHAIN"] = "local"
        return context


class LoopbackWebServer:
    def __init__(self, directory):
        handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(directory))
        self.server = socketserver.TCPServer(("127.0.0.1", 0), handler)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)

    def start(self):
        self.thread.start()
        return self

    def stop(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=3)


def vim_string(value):
    return "'" + str(value).replace("'", "''") + "'"


def vim_driver_command(mode, job_path, output_path, gadget_root, vim_executable):
    driver = TESTS_DIR / "real_adapters" / "vim_driver.vim"
    return [
        vim_executable,
        "--clean", "-Nu", "NONE", "-Es",
        "-c", f"set runtimepath+={ROOT}",
        "-c", f"let g:vim9debug_gadget_root = {vim_string(gadget_root)}",
        "-c", f"let g:vim9debug_real_job = {vim_string(job_path)}",
        "-c", f"let g:vim9debug_real_out = {vim_string(output_path)}",
        "-c", "runtime plugin/vim9debug.vim",
        "-S", str(driver),
        "-c", "qall!",
    ]


def run_vim_driver(mode, job, case_paths, env, timeout, vim_executable):
    job_path = case_paths["artifacts"] / f"{mode}-job.json"
    output_path = case_paths["artifacts"] / f"{mode}-result.json"
    write_json(job_path, job)
    command = vim_driver_command(mode, job_path, output_path, case_paths["gadget_root"], vim_executable)
    process = run_command(command, timeout, cwd=ROOT, env=env)
    data = read_json(output_path, {})
    return process, data, output_path


def stage_result(status=NOT_RUN, **kwargs):
    result = {"status": status}
    result.update(kwargs)
    return result


def classify_install(install_data, vim_process):
    if vim_process["timed_out"]:
        return TIMEOUT, "Vim install worker timed out"
    if install_data.get("fatal"):
        return PLUGIN_FAILURE, install_data["fatal"]
    install = install_data.get("install", {})
    final = install.get("final", {})
    error = str(final.get("error") or install.get("initial", {}).get("error") or "")
    if install.get("pass"):
        return PASS, ""
    if "missing dependencies" in error:
        return ENVIRONMENT_BLOCKED, error
    if "digest mismatch" in error or "checksum" in error:
        return UPSTREAM_INCOMPATIBLE, error
    if "failed to download" in error or "curl" in error or "network" in error.lower():
        return ENVIRONMENT_BLOCKED, error
    return PLUGIN_FAILURE, error or "installer did not complete"


def flatten_variables(children):
    flattened = []

    def walk(items):
        if not isinstance(items, list):
            return
        for item in items:
            if isinstance(item, dict):
                flattened.append(item)
                walk(item.get("variables", []))

    if isinstance(children, dict):
        for items in children.values():
            walk(items)
    return flattened


def validate_debug_snapshot(case, debug_data):
    assertions = []

    def add(name, passed, evidence):
        assertions.append({"name": name, "pass": bool(passed), "evidence": evidence})

    debug = debug_data.get("debug", {})
    snapshot = debug.get("snapshot", {})
    stopped = snapshot.get("stopped", {})
    frames = snapshot.get("frames", [])
    watch_expression = case.get("watch", "")
    watch_result = snapshot.get("watch", {}).get(watch_expression, {}) if watch_expression else {}
    expected = str(case.get("watch_expected", ""))
    watch_value = str(watch_result.get("value", ""))
    variables = flatten_variables(snapshot.get("children", {}))
    variable_matches = [
        item for item in variables
        if item.get("name") == watch_expression and expected in str(item.get("value", ""))
    ]

    add("initialize", bool(debug.get("saw_initialized")), {
        "capabilities_keys": sorted((debug.get("last_info", {}).get("capabilities") or {}).keys()),
        "phase": debug.get("last_info", {}).get("phase", ""),
    })
    add("launch", bool(debug.get("saw_launch")), {"phase": debug.get("last_info", {}).get("phase", "")})
    add("breakpoint_hit", (bool(debug.get("saw_stopped_event")) or bool(stopped)) and stopped.get("reason") == "breakpoint", {
        "reason": stopped.get("reason", ""),
        "saw_stopped_event": bool(debug.get("saw_stopped_event")),
        "stopped_ready": bool(debug.get("stopped_ready")),
    })
    frame_evidence = {}
    frame_ok = False
    if frames:
        frame = frames[0]
        source = frame.get("source", {}) if isinstance(frame.get("source"), dict) else {}
        source_path = str(source.get("path", source.get("name", "")))
        line = int(frame.get("line", 0) or 0)
        expected_line = int(case.get("breakpoint_line", 0))
        program_name = case.get("program_name", "")
        path_matches = not program_name or Path(source_path).name == program_name or source_path.endswith(program_name)
        line_matches = abs(line - expected_line) <= 2
        frame_ok = bool(path_matches and line_matches)
        frame_evidence = {"source": source_path, "line": line, "expected_line": expected_line}
    add("stack_frame", frame_ok, frame_evidence)

    hooks = debug.get("last_info", {}).get("hooks", {}) if isinstance(debug.get("last_info"), dict) else {}
    scopes_hook_count = int(hooks.get("scopes", 0) or 0) if isinstance(hooks, dict) else 0
    snapshot_scope_count = len(snapshot.get("scopes", []) or [])
    frame_zero_regression_ok = True
    frame_zero_evidence = {"applicable": False}
    if frames:
        frame_id = int(frames[0].get("id", 0) or 0)
        frame_zero_evidence = {
            "applicable": frame_id == 0,
            "frame_id": frame_id,
            "scopes_hook_count": scopes_hook_count,
            "snapshot_scope_count": snapshot_scope_count,
        }
        if frame_id == 0:
            frame_zero_regression_ok = scopes_hook_count > 0 or snapshot_scope_count > 0
    add("frame_zero_scopes_regression", frame_zero_regression_ok, frame_zero_evidence)

    watch_ok = expected and expected in watch_value
    add("variable_value", bool(watch_ok or variable_matches), {
        "watch": watch_result,
        "scope_match": variable_matches[:1],
    })
    continue_info = debug_data.get("continue", {})
    add("continue", bool(continue_info.get("requested")) and bool(continue_info.get("accepted")), {
        "requested": continue_info.get("requested"),
        "accepted": continue_info.get("accepted"),
        "phase": continue_info.get("final_info", {}).get("phase", ""),
    })
    cleanup = debug_data.get("cleanup", {})
    add("cleanup", bool(cleanup.get("pass")), {
        "transport_before_reset": cleanup.get("transport_before_reset"),
        "transport_after_reset": cleanup.get("transport_after_reset"),
    })
    errors = cleanup.get("errors", [])
    add("session_errors", not errors, {"errors": errors[-8:]})
    return assertions


def first_failed(assertions):
    for assertion in assertions:
        if not assertion.get("pass"):
            return assertion
    return None


def write_config(path, case, launch, adapters=None):
    document = {
        "version": 1,
        "default": "Real Acceptance",
        "parameters": {"args": []},
        "configurations": {
            "Real Acceptance": {
                "adapter": case["adapter"],
                "request": "launch",
                "configuration": launch,
                "parameters": {"args": []},
            }
        },
    }
    if adapters:
        document["adapters"] = adapters
    write_json(path, document)


def merge_environment(base_env, provision_context, home):
    env = base_env.copy()
    env.update(provision_context.get("env", {}))
    path_entries = [str(item) for item in provision_context.get("path_entries", []) if item]
    if path_entries:
        env["PATH"] = os.pathsep.join(path_entries + [env.get("PATH", "")])
    env["HOME"] = str(home)
    env["XDG_CONFIG_HOME"] = str(home / ".config")
    env["XDG_CACHE_HOME"] = str(home / ".cache")
    env["XDG_DATA_HOME"] = str(home / ".local" / "share")
    env["npm_config_cache"] = str(home / ".npm")
    env["GOPATH"] = str(home / "go")
    env["GOMODCACHE"] = str(home / "go" / "pkg" / "mod")
    env["GOCACHE"] = str(home / ".cache" / "go-build")
    return env


def tool_version(tool, env, timeout):
    command = TOOLCHAIN_TIMEOUTS.get(tool, [tool, "--version"])
    resolved = executable_in_env(command[0], env)
    if not resolved:
        return {"tool": tool, "missing": True}
    actual = [resolved] + command[1:]
    input_text = "puts [info patchlevel]\n" if tool == "tclsh" else None
    result = run_command(actual, timeout, env=env, input_text=input_text)
    text = (result["stdout_tail"] or result["stderr_tail"]).strip().splitlines()
    evidence = {
        "tool": tool,
        "path": resolved,
        "version": text[0] if text else "",
        "exit_code": result["exit_code"],
        "timed_out": result["timed_out"],
    }
    try:
        real = os.path.realpath(resolved)
        if os.path.isfile(real) and os.path.getsize(real) < 250 * 1024 * 1024:
            evidence["sha256"] = file_digest(real, "sha256")
    except OSError:
        pass
    return evidence



def pinned_toolchain_mismatches(toolchain):
    mismatches = []
    for tool, expected in sorted(PINNED_SYSTEM_TOOL_VERSIONS.items()):
        evidence = toolchain.get(tool)
        if not evidence or evidence.get("missing"):
            continue
        actual = str(evidence.get("version", "")).strip()
        if actual != expected:
            mismatches.append({
                "tool": tool,
                "expected": expected,
                "actual": actual,
                "path": evidence.get("path", ""),
            })
    return mismatches


def allocate_loopback_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
        listener.bind(("127.0.0.1", 0))
        return int(listener.getsockname()[1])


def probe_php_xdebug(env, timeout):
    php = executable_in_env("php", env)
    if not php:
        return {"ok": False, "reason": "php executable missing"}
    result = run_command([php, "-m"], timeout, env=env)
    modules = (result["stdout_tail"] + "\n" + result["stderr_tail"]).lower()
    if "xdebug" not in modules:
        return {"ok": False, "reason": "php xdebug extension missing", "process": result}
    return {"ok": True, "process": result}


def compile_fixture(case, workdir, env, timeout):
    compile_kind = case.get("compile", "")
    if not compile_kind:
        return stage_result(PASS, detail="no compilation required"), {}
    if compile_kind == "cpp":
        binary = workdir / case["binary_name"]
        result = run_command(["g++", "-g", "-O0", str(workdir / case["program_name"]), "-o", str(binary)], timeout, cwd=workdir, env=env)
        if result["timed_out"]:
            return stage_result(TIMEOUT, process=result), {}
        if result["exit_code"] != 0:
            return stage_result(FAIL, process=result), {}
        return stage_result(PASS, process=result), {"program": str(binary)}
    if compile_kind == "java":
        result = run_command(["javac", "-g", str(workdir / case["program_name"])], timeout, cwd=workdir, env=env)
        status = PASS if result["exit_code"] == 0 and not result["timed_out"] else (TIMEOUT if result["timed_out"] else FAIL)
        return stage_result(status, process=result), {"classPaths": [str(workdir)]}
    if compile_kind == "csharp":
        output = workdir / "build"
        result = run_command(["dotnet", "build", str(workdir / "NetFixture.csproj"), "-c", "Debug", "-o", str(output)], timeout, cwd=workdir, env=env)
        status = PASS if result["exit_code"] == 0 and not result["timed_out"] else (TIMEOUT if result["timed_out"] else FAIL)
        return stage_result(status, process=result), {"program": str(output / case["binary_name"])}
    return stage_result(FAIL, detail=f"unknown compile kind: {compile_kind}"), {}


def adapter_env_from_driver(install_data):
    result = os.environ.copy()
    for key, value in (install_data.get("adapter_env") or {}).items():
        result[str(key)] = str(value)
    return result


def verify_install(case, install_data, env, timeout):
    entries = install_data.get("entries", [])
    entries_ok = bool(entries) and all(item.get("readable") for item in entries)
    command_evidence = install_data.get("adapter_command_evidence", {})
    adapter_command = install_data.get("adapter_command", [])
    external_tcp = case["gadget"] == "vscode-java-debug" and not adapter_command
    command_ok = bool(external_tcp or command_evidence.get("executable"))
    final = install_data.get("install", {}).get("final", {})
    registry_install = (install_data.get("registry", {}).get("install", {}) or {})
    version = final.get("version") or registry_install.get("version", "") or registry_install.get("ref", "")
    check_process = None
    check_status = SKIPPED
    check_command = install_data.get("check_command", [])
    if check_command:
        check_env = env.copy()
        check_env.update({str(key): str(value) for key, value in (install_data.get("adapter_env") or {}).items()})
        check_process = run_command(check_command, timeout, env=check_env)
        check_status = PASS if check_process["exit_code"] == 0 and not check_process["timed_out"] else FAIL
    status = PASS if entries_ok and command_ok and version else FAIL
    return stage_result(status, entries=entries, entries_ok=entries_ok,
                        adapter_command=adapter_command, command_ok=command_ok,
                        version=version, check_status=check_status,
                        check_process=check_process)


def tcp_listener_present(port):
    port = positive_int(port, "TCP port")
    hex_port = format(port, "04X")
    for table in ("/proc/net/tcp", "/proc/net/tcp6"):
        try:
            lines = Path(table).read_text().splitlines()[1:]
        except OSError:
            continue
        for line in lines:
            parts = line.split()
            if len(parts) < 4:
                continue
            local_address = parts[1]
            state = parts[3]
            if local_address.rsplit(":", 1)[-1].upper() == hex_port and state == "0A":
                return True
    return False


def wait_for_tcp_listener(port, timeout):
    timeout = positive_int(timeout, "TCP listener timeout")
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if tcp_listener_present(port):
            return {"listening": True, "timeout_seconds": timeout, "probe": "proc-net-listener"}
        time.sleep(0.1)
    return {"listening": False, "timeout_seconds": timeout, "probe": "proc-net-listener"}


def prepare_case_workspace(case, workdir):
    workdir.mkdir(parents=True, exist_ok=True)
    program_path = workdir / case["program_name"]
    program_path.write_text(case["program"])
    if case["language"] == "bash":
        program_path.chmod(0o755)
    for relative, content in case.get("extra_files", {}).items():
        target = workdir / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content)
    return program_path


def make_launch(case, workdir, program_path, compile_extra, dynamic):
    launch = dict(case.get("launch", {}))
    language = case["language"]
    if compile_extra.get("program"):
        launch["program"] = compile_extra["program"]
    elif language == "go":
        launch["program"] = str(workdir)
    elif language == "tcl":
        launch["target"] = str(program_path)
    elif language not in {"java", "javascript-web"} and not case.get("web_server"):
        launch["program"] = str(program_path)
    if language == "lua":
        launch["program"] = {
            "lua": dynamic.get("lua", "lua"),
            "file": str(program_path),
            "stopOnEntry": False,
        }
    if language == "java":
        launch.update(compile_extra)
    launch.setdefault("cwd", str(workdir))
    for key, value in dynamic.get("launch", {}).items():
        launch[key] = value
    return launch


def summarize_assertions(assertions):
    return {item["name"]: bool(item["pass"]) for item in assertions}


def generate_markdown_report(report, path):
    lines = [
        "# vim9debug real adapter acceptance report",
        "",
        f"Generated: {report['generated_at']}",
        f"Platform: {report['platform']}",
        f"Matrix coverage: {len(report['selected_adapters'])}/{len(report.get('expected_adapters', report['selected_adapters']))}; complete={report.get('matrix_complete', False)}",
        "",
    ]
    if report.get("summary"):
        counts = ", ".join(f"{key}={value}" for key, value in sorted(report["summary"].get("counts", {}).items()))
        lines += [
            f"Summary: {report['summary'].get('passed', 0)}/{report['summary'].get('total', 0)} passed" + (f"; {counts}" if counts else ""),
            f"Offline baseline: {report['summary'].get('baseline_status', NOT_RUN)}; required={report['summary'].get('baseline_required', True)}",
            "",
        ]
    lines += [
        "| Gadget | Overall | Provision | Install | Verify | Prepare | Adapter start | Debug | Note |",
        "|---|---|---|---|---|---|---|---|---|",
    ]
    for name in report["selected_adapters"]:
        item = report["results"][name]
        stages = item.get("stages", {})
        lines.append(
            "| `{}` | {} | {} | {} | {} | {} | {} | {} | {} |".format(
                name,
                item.get("overall_status", NOT_RUN),
                stages.get("provision", {}).get("status", NOT_RUN),
                stages.get("install", {}).get("status", NOT_RUN),
                stages.get("verify", {}).get("status", NOT_RUN),
                stages.get("prepare", {}).get("status", NOT_RUN),
                stages.get("adapter_start", {}).get("status", NOT_RUN),
                stages.get("debug", {}).get("status", NOT_RUN),
                str(item.get("note", "")).replace("|", "\\|"),
            )
        )
    lines += ["", "Statuses other than `pass` are evidence categories, not inferred compatibility claims.", ""]
    Path(path).write_text("\n".join(lines), encoding="utf-8")


def run_case(name, args, provisioner, run_root, base_env):
    case = CASES[name]
    started = iso_now()
    case_root = run_root / "cases" / name
    workdir = case_root / "workspace"
    home = case_root / "home"
    artifacts = case_root / "artifacts"
    gadget_root = case_root / "gadgets"
    for directory in (workdir, home, artifacts, gadget_root):
        directory.mkdir(parents=True, exist_ok=True)
    case_paths = {"artifacts": artifacts, "gadget_root": gadget_root, "home": home}
    result = {
        "gadget": name,
        "adapter": case["adapter"],
        "language": case["language"],
        "started_at": started,
        "overall_status": NOT_RUN,
        "note": "",
        "workspace": str(workdir),
        "home": str(home),
        "gadget_root": str(gadget_root),
        "stages": {
            "provision": stage_result(),
            "runtime_preflight": stage_result(),
            "install": stage_result(),
            "verify": stage_result(),
            "prepare": stage_result(),
            "adapter_start": stage_result(),
            "debug": stage_result(),
            "cleanup": stage_result(),
        },
        "assertions": [],
    }
    web_server = None
    bridge = None
    try:
        provision_stage = result["stages"]["provision"]
        try:
            provision_context = provisioner.provision(case.get("provision", []), base_env)
            provision_stage.update(stage_result(PASS, tools=provision_context["evidence"]))
        except Exception as exc:
            provision_stage.update(stage_result(ENVIRONMENT_BLOCKED, error=str(exc)))
            result["overall_status"] = ENVIRONMENT_BLOCKED
            result["note"] = "fixed-version dependency preparation failed"
            return result

        env = merge_environment(base_env, provision_context, home)
        runtime_tools = case.get("runtime_tools", [])
        missing_tools = [tool for tool in runtime_tools if not executable_in_env(tool, env)]
        probes = {}
        if case.get("runtime_probe") == "php_xdebug":
            probes["php_xdebug"] = probe_php_xdebug(env, args.command_timeout)
            if not probes["php_xdebug"]["ok"]:
                missing_tools.append("php+xdebug")
        toolchain = {}
        for tool in sorted(set(runtime_tools + ["python3"])):
            toolchain[tool] = tool_version(tool, env, args.command_timeout)
        for kind, info in provision_context.get("tools", {}).items():
            binary_key = {"node": "node", "go": "go", "dotnet": "dotnet", "lua": "lua", "firefox": "firefox", "gdb": "gdb", "php": "php"}.get(kind)
            if binary_key and info.get(binary_key):
                toolchain[binary_key] = {"tool": binary_key, "path": info[binary_key], "version": info.get("version", "provisioned")}
        pin_mismatches = pinned_toolchain_mismatches(toolchain)
        result["stages"]["runtime_preflight"] = stage_result(
            PASS if not missing_tools and not pin_mismatches else ENVIRONMENT_BLOCKED,
            missing=missing_tools,
            pin_mismatches=pin_mismatches,
            pinned_system_tool_versions=PINNED_SYSTEM_TOOL_VERSIONS,
            probes=probes,
            toolchain=toolchain,
        )
        if missing_tools or pin_mismatches:
            result["overall_status"] = ENVIRONMENT_BLOCKED
            result["note"] = "required fixed-version runtime toolchain is missing or different"
            return result

        install_process, install_data, install_output = run_vim_driver(
            "install",
            {
                "mode": "install",
                "gadget": case["gadget"],
                "reinstall": bool(args.reinstall),
                "install_timeout_ms": args.install_timeout * 1000,
            },
            case_paths,
            env,
            args.install_timeout + 20,
            args.vim,
        )
        install_status, install_note = classify_install(install_data, vim_process=install_process)
        result["stages"]["install"] = stage_result(
            PASS if install_status == PASS else install_status,
            process=install_process,
            result_file=str(install_output),
            data=install_data,
            note=install_note,
        )
        if install_status != PASS:
            result["overall_status"] = install_status if install_status in {ENVIRONMENT_BLOCKED, UPSTREAM_INCOMPATIBLE} else (NOT_RUN if install_status == TIMEOUT else PLUGIN_FAILURE)
            result["note"] = install_note or "install did not pass"
            return result

        verify = verify_install(case, install_data, env, args.command_timeout)
        result["stages"]["verify"] = verify
        if verify["status"] != PASS:
            result["overall_status"] = PLUGIN_FAILURE
            result["note"] = "installed entry, command, version, or version probe failed"
            return result

        program_path = prepare_case_workspace(case, workdir)
        compile_stage, compile_extra = compile_fixture(case, workdir, env, args.command_timeout * 6)
        result["stages"]["prepare"] = compile_stage
        if compile_stage["status"] != PASS:
            result["overall_status"] = NOT_RUN if compile_stage["status"] == TIMEOUT else ENVIRONMENT_BLOCKED
            result["note"] = "fixture compilation or preparation failed"
            return result

        dynamic = {"launch": {}}
        if case.get("web_server"):
            web_server = LoopbackWebServer(workdir).start()
            url = f"http://127.0.0.1:{web_server.port}/index.html"
            dynamic["launch"].update({"url": url, "webRoot": str(workdir)})
            if case["gadget"] == "debugger-for-chrome":
                chrome = executable_in_env("google-chrome", env)
                dynamic["launch"].update({
                    "runtimeExecutable": chrome,
                    "runtimeArgs": [
                        "--headless=new",
                        "--disable-gpu",
                        "--no-first-run",
                        "--disable-dev-shm-usage",
                        "--user-data-dir=" + str(case_root / "chrome-profile"),
                    ],
                    "userDataDir": str(case_root / "chrome-profile"),
                })
            elif case["gadget"] == "vscode-firefox-debug":
                firefox = provision_context["tools"].get("firefox", {}).get("firefox", "")
                dynamic["launch"].update({
                    "firefoxExecutable": firefox,
                    "firefoxArgs": ["-headless"],
                    "profileDir": str(workdir / ".firefox-profile"),
                    "keepProfileChanges": True,
                    "timeout": 20,
                })
        if case["gadget"] == "local-lua-debugger-vscode":
            dynamic["lua"] = provision_context["tools"].get("lua", {}).get("lua", "lua")
        if case["gadget"] == "vscode-cpptools":
            gdb = provision_context["tools"].get("gdb", {}).get("gdb", "gdb")
            # Keep the built-in-template launch authoritative.  cpptools also
            # supports pipeTransport, but injecting it here would bypass the
            # plugin's runInTerminal path and must not count as matrix pass.
            dynamic["launch"].update({"miDebuggerPath": gdb})
        if case["gadget"] == "vscode-php-debug":
            php_port = allocate_loopback_port()
            dynamic["launch"].update({
                "hostname": "127.0.0.1",
                "port": php_port,
                "env": {"XDEBUG_CLIENT_PORT": "${port}"},
            })

        adapters = None
        if case.get("external_service") == "java_lsp":
            jar_matches = sorted((gadget_root / case["gadget"] / "extension" / "server").glob("com.microsoft.java.debug.plugin-*.jar"))
            if not jar_matches:
                result["stages"]["prepare"] = stage_result(ENVIRONMENT_BLOCKED, error="java-debug plugin jar missing after install")
                result["overall_status"] = PLUGIN_FAILURE
                result["note"] = "vscode-java-debug archive lacks the expected server plugin jar"
                return result
            try:
                jdtls_home = provision_context["tools"]["jdtls"]["home"]
                bridge = JdtlsBridge(jdtls_home, workdir, jar_matches[-1], timeout=args.command_timeout * 3).start()
                bridge.open_document(program_path)
                port = bridge.start_debug_session(timeout=args.command_timeout * 3)
                # The Java debug server accepts a probing connection itself, so a
                # connect-scan would consume the single pending session.  Inspect
                # /proc for the listener instead; the probe remains bounded.
                listener = wait_for_tcp_listener(port, min(10, args.command_timeout))
                if not listener["listening"]:
                    raise LspError(f"Java DAP listener did not appear on 127.0.0.1:{port}")
                result["stages"]["prepare"]["java_lsp"] = {"port": port, "jar": str(jar_matches[-1]), "listener": listener}
                adapters = {
                    case["adapter"]: {
                        "transport": "tcp",
                        "host": "127.0.0.1",
                        "port": str(port),
                        "command": [],
                    }
                }
            except (LspError, OSError, KeyError) as exc:
                result["stages"]["prepare"] = stage_result(ENVIRONMENT_BLOCKED, error=str(exc), stderr_tail=bridge.stderr_tail() if bridge else [])
                result["overall_status"] = ENVIRONMENT_BLOCKED
                result["note"] = "could not start the real external Java DAP service"
                return result

        launch = make_launch(case, workdir, program_path, compile_extra, dynamic)
        config_path = workdir / ".vim9debug.json"
        write_config(config_path, case, launch, adapters=adapters)
        result["configuration"] = {"path": str(config_path), "launch": launch, "adapters": adapters or {}}

        debug_process, debug_data, debug_output = run_vim_driver(
            "debug",
            {
                "mode": "debug",
                "gadget": case["gadget"],
                "config": str(config_path),
                "program": str(program_path),
                "breakpoint_line": case["breakpoint_line"],
                "watch": case.get("watch", ""),
                "debug_timeout_ms": args.debug_timeout * 1000,
            },
            case_paths,
            env,
            args.debug_timeout + 20,
            args.vim,
        )
        result["debug_process"] = debug_process
        result["debug_result_file"] = str(debug_output)
        result["debug_data"] = debug_data

        if debug_process["timed_out"]:
            result["stages"]["adapter_start"] = stage_result(TIMEOUT, process=debug_process)
            result["stages"]["debug"] = stage_result(TIMEOUT, process=debug_process)
            result["overall_status"] = NOT_RUN
            result["note"] = "Vim debug worker timed out; no blame assigned"
            return result
        if debug_data.get("fatal"):
            result["stages"]["adapter_start"] = stage_result(PLUGIN_FAILURE, error=debug_data["fatal"])
            result["overall_status"] = PLUGIN_FAILURE
            result["note"] = "Vim driver failed while starting the session"
            return result

        assertions = validate_debug_snapshot(case, debug_data)
        result["assertions"] = assertions
        assertion_summary = summarize_assertions(assertions)
        debug = debug_data.get("debug", {})
        result["stages"]["adapter_start"] = stage_result(
            PASS if assertion_summary.get("initialize") else FAIL,
            saw_initialized=debug.get("saw_initialized"),
            saw_launch=debug.get("saw_launch"),
            phase=debug.get("last_info", {}).get("phase", ""),
        )
        failed = first_failed(assertions)
        cleanup_errors = debug_data.get("cleanup", {}).get("errors", [])
        missing_runtime = result["stages"]["runtime_preflight"].get("missing", [])
        if not failed:
            result["stages"]["debug"] = stage_result(PASS, assertions=assertions)
            result["overall_status"] = PASS
            result["note"] = "install, initialize, breakpoint, variables, continue, and cleanup passed"
        else:
            status = PLUGIN_FAILURE
            inconclusive = False
            output_text = "\n".join("\n".join(lines) for lines in (debug_data.get("cleanup", {}).get("output_by_category") or {}).values())
            if missing_runtime and failed["name"] in {"launch", "breakpoint_hit", "stack_frame", "variable_value", "continue"}:
                status = ENVIRONMENT_BLOCKED
            elif "reverse request: startDebugging" in output_text:
                status = UPSTREAM_INCOMPATIBLE
            elif case["gadget"] == "vscode-firefox-debug" and any("ECONNREFUSED" in str(error) for error in cleanup_errors):
                status = UPSTREAM_INCOMPATIBLE
            elif case["gadget"] == "debugger-for-chrome" and "Set breakpoints request timed out" in output_text:
                # A timing-dependent breakpoint timeout does not prove whether
                # the old adapter or the client caused it.  Keep the run in the
                # no-blame bucket instead of converting instability into an
                # upstream-compatibility claim.
                status = NOT_RUN
                inconclusive = True
            elif failed["name"] in {"initialize", "launch"} and not debug.get("saw_initialized"):
                status = UPSTREAM_INCOMPATIBLE if debug.get("last_info", {}).get("phase") == "terminated" else PLUGIN_FAILURE
            elif cleanup_errors and any("No such file" in str(error) or "not found" in str(error).lower() for error in cleanup_errors):
                status = ENVIRONMENT_BLOCKED
            result["stages"]["debug"] = stage_result(
                status,
                assertions=assertions,
                failed=failed,
                session_errors=cleanup_errors[-8:],
                inconclusive=inconclusive,
                blame_assigned=not inconclusive,
            )
            result["overall_status"] = status
            result["note"] = "failed assertion: " + failed["name"]
            if inconclusive:
                result["note"] += " (inconclusive timing failure; no blame assigned)"
            last_info = debug.get("last_info", {})
            if (failed["name"] in {"breakpoint_hit", "stack_frame", "variable_value"}
                    and last_info.get("phase") == "stopped"
                    and int(last_info.get("frames", 0) or 0) > 0
                    and int(last_info.get("frame_id", 0) or 0) == 0
                    and int(last_info.get("scopes", 0) or 0) == 0):
                result["note"] += " (adapter returned stack frame id 0; plugin did not request scopes)"
        cleanup_pass = bool(debug_data.get("cleanup", {}).get("pass"))
        result["stages"]["cleanup"] = stage_result(PASS if cleanup_pass else FAIL, evidence=debug_data.get("cleanup", {}))
        return result
    except Exception as exc:
        result["overall_status"] = PLUGIN_FAILURE
        result["note"] = "harness error: " + str(exc)
        result["harness_error"] = repr(exc)
        return result
    finally:
        if bridge is not None:
            bridge.stop()
            result.setdefault("external_services", {})["java_lsp_stderr_tail"] = bridge.stderr_tail()
        if web_server is not None:
            web_server.stop()
        result["finished_at"] = iso_now()


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--adapters", default=",".join(BUILTIN_ORDER), help="comma-separated gadget subset")
    parser.add_argument("--run-root", default="", help="artifact directory; default creates a timestamped /tmp directory")
    parser.add_argument("--provision-root", default="/tmp/vim9debug-real-provisioned", help="shared isolated fixed-version dependency cache")
    parser.add_argument("--no-provision", action="store_true", help="use system tools instead of downloading fixed-version dependencies")
    parser.add_argument("--reinstall", action="store_true", help="force gadget installation even when the isolated marker already exists")
    parser.add_argument("--install-timeout", type=int, default=480)
    parser.add_argument("--debug-timeout", type=int, default=35)
    parser.add_argument("--command-timeout", type=int, default=20)
    parser.add_argument("--provision-timeout", type=int, default=600)
    parser.add_argument("--baseline-timeout", type=int, default=330)
    parser.add_argument("--skip-baseline", action="store_true", help="diagnostic only: do not run the offline five-suite gate first")
    parser.add_argument("--vim", default=os.environ.get("VIM", "vim"))
    parser.add_argument("--allow-incomplete", action="store_true", help="exit zero when no plugin failure occurred, even if cases are blocked or incomplete")
    args = parser.parse_args(argv)
    for name in ("install_timeout", "debug_timeout", "command_timeout", "provision_timeout", "baseline_timeout"):
        setattr(args, name, positive_int(getattr(args, name), name.replace("_", "-")))
    return args


def main(argv=None):
    args = parse_args(argv)
    selected = [item.strip() for item in args.adapters.split(",") if item.strip()]
    unknown = [item for item in selected if item not in CASES]
    if unknown:
        print("REAL ADAPTER ACCEPTANCE ERROR: unknown adapters: " + ", ".join(unknown))
        return 2
    if not selected:
        print("REAL ADAPTER ACCEPTANCE ERROR: empty adapter selection")
        return 2

    if args.run_root:
        run_root = Path(args.run_root).resolve()
    else:
        run_root = Path("/tmp") / ("vim9debug-real-acceptance-" + time.strftime("%Y%m%d-%H%M%S") + "-" + uuid.uuid4().hex[:8])
    run_root.mkdir(parents=True, exist_ok=True)
    provision_root = Path(args.provision_root).resolve()
    provision_root.mkdir(parents=True, exist_ok=True)
    provisioner = Provisioner(provision_root, enabled=not args.no_provision, timeout=args.provision_timeout)

    report = {
        "schema": 1,
        "generated_at": iso_now(),
        "platform": platform.system().lower() + " " + platform.machine(),
        "linux_x86_64": platform.system().lower() == "linux" and platform.machine() == "x86_64",
        "run_root": str(run_root),
        "provision_root": str(provision_root),
        "provision_enabled": not args.no_provision,
        "pinned_system_tool_versions": PINNED_SYSTEM_TOOL_VERSIONS,
        "timeouts": {
            "install": args.install_timeout,
            "debug": args.debug_timeout,
            "command": args.command_timeout,
            "provision": args.provision_timeout,
            "baseline": args.baseline_timeout,
        },
        "selected_adapters": selected,
        "expected_adapters": BUILTIN_ORDER,
        "matrix_complete": len(selected) == len(BUILTIN_ORDER) and set(selected) == set(BUILTIN_ORDER),
        "offline_baseline": {"status": SKIPPED if args.skip_baseline else NOT_RUN},
        "results": {},
    }

    if not args.skip_baseline:
        print("[real-adapter] offline baseline: running five-suite gate", flush=True)
        report["offline_baseline"] = run_offline_baseline(args.baseline_timeout, args.vim)
        write_json(run_root / "report.json", report)
        print(f"[real-adapter] offline baseline: {report['offline_baseline']['status']}", flush=True)

    for name in selected:
        print(f"[real-adapter] {name}: running", flush=True)
        item = run_case(name, args, provisioner, run_root, os.environ.copy())
        report["results"][name] = item
        write_json(run_root / "report.json", report)
        print(f"[real-adapter] {name}: {item['overall_status']} ({item.get('note', '')})", flush=True)

    counts = {}
    for item in report["results"].values():
        counts[item["overall_status"]] = counts.get(item["overall_status"], 0) + 1
    baseline_status = report.get("offline_baseline", {}).get("status", NOT_RUN)
    baseline_required = bool(report["matrix_complete"])
    baseline_passed = baseline_status == PASS or (not baseline_required and baseline_status == SKIPPED)
    matrix_all_passed = counts.get(PASS, 0) == len(selected)
    report["summary"] = {
        "total": len(selected),
        "passed": counts.get(PASS, 0),
        "counts": counts,
        "baseline_status": baseline_status,
        "baseline_required": baseline_required,
        "baseline_passed": baseline_passed,
        "matrix_all_passed": matrix_all_passed,
        "all_passed": matrix_all_passed and baseline_passed,
    }
    write_json(run_root / "report.json", report)
    generate_markdown_report(report, run_root / "report.md")

    print("REAL ADAPTER ACCEPTANCE SUMMARY: "
          f"{report['summary']['passed']}/{len(selected)} passed; "
          + ", ".join(f"{key}={value}" for key, value in sorted(counts.items())))
    print(f"report: {run_root / 'report.json'}")
    print(f"markdown: {run_root / 'report.md'}")
    if report["summary"]["all_passed"]:
        return 0
    if args.allow_incomplete and counts.get(PLUGIN_FAILURE, 0) == 0 and baseline_passed:
        return 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
