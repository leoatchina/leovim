"""Minimal JDT LS client used only by the real-adapter acceptance harness."""

import json
import os
from pathlib import Path
import queue
import shutil
import signal
import subprocess
import threading
import time


class LspError(RuntimeError):
    pass


class JdtlsBridge:
    def __init__(self, jdtls_home, workspace, debug_plugin_jar, java_executable="java", timeout=45):
        self.jdtls_home = Path(jdtls_home)
        self.workspace = Path(workspace)
        self.debug_plugin_jar = Path(debug_plugin_jar)
        self.java_executable = java_executable
        self.timeout = timeout
        self.process = None
        self.messages = queue.Queue()
        self.stderr_lines = []
        self.next_id = 0
        self.write_lock = threading.Lock()

    def _launcher_jar(self):
        matches = sorted((self.jdtls_home / "plugins").glob("org.eclipse.equinox.launcher_*.jar"))
        if not matches:
            raise LspError(f"JDT LS launcher jar not found in {self.jdtls_home / 'plugins'}")
        return matches[-1]

    def start(self):
        data_dir = self.workspace / ".jdtls-data"
        config_copy = self.workspace / ".jdtls-config"
        data_dir.mkdir(parents=True, exist_ok=True)
        config_copy.mkdir(parents=True, exist_ok=True)
        source_config = self.jdtls_home / "config_linux"
        if source_config.is_dir():
            shutil.copytree(source_config, config_copy, dirs_exist_ok=True)
        command = [
            self.java_executable,
            "-Declipse.application=org.eclipse.jdt.ls.core.id1",
            "-Dosgi.bundles.defaultStartLevel=4",
            "-Declipse.product=org.eclipse.jdt.ls.core.product",
            "-Dlog.level=ERROR",
            "-Xmx1G",
            "--add-modules=ALL-SYSTEM",
            "--add-opens", "java.base/java.util=ALL-UNNAMED",
            "--add-opens", "java.base/java.lang=ALL-UNNAMED",
            "-jar", str(self._launcher_jar()),
            "-configuration", str(config_copy),
            "-data", str(data_dir),
        ]
        self.process = subprocess.Popen(
            command,
            cwd=self.jdtls_home,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            bufsize=0,
            start_new_session=True,
        )
        threading.Thread(target=self._read_loop, daemon=True).start()
        threading.Thread(target=self._stderr_loop, daemon=True).start()
        root_uri = self.workspace.resolve().as_uri()
        self.request("initialize", {
            "processId": os.getpid(),
            "rootUri": root_uri,
            "workspaceFolders": [{"uri": root_uri, "name": self.workspace.name}],
            "capabilities": {
                "workspace": {"executeCommand": {}, "configuration": True},
                "textDocument": {"synchronization": {"didOpen": True}},
            },
            "initializationOptions": {
                "bundles": [str(self.debug_plugin_jar)],
            },
        }, timeout=self.timeout)
        self.notify("initialized", {})
        return self

    def _read_exactly(self, count):
        chunks = []
        remaining = count
        while remaining > 0:
            chunk = self.process.stdout.read(remaining)
            if not chunk:
                raise EOFError("JDT LS stdout closed")
            chunks.append(chunk)
            remaining -= len(chunk)
        return b"".join(chunks)

    def _read_loop(self):
        try:
            while True:
                headers = {}
                while True:
                    line = self.process.stdout.readline()
                    if not line:
                        raise EOFError("JDT LS stdout closed")
                    line = line.strip()
                    if not line:
                        break
                    if b":" in line:
                        key, value = line.split(b":", 1)
                        headers[key.decode("ascii").lower()] = value.strip().decode("ascii")
                length = int(headers.get("content-length", "0"))
                if length <= 0:
                    continue
                body = self._read_exactly(length)
                self.messages.put(json.loads(body.decode("utf-8")))
        except Exception as exc:
            self.messages.put({"jsonrpc": "2.0", "method": "harness/readerError", "params": str(exc)})

    def _stderr_loop(self):
        try:
            for raw in iter(self.process.stderr.readline, b""):
                text = raw.decode("utf-8", "replace").rstrip()
                if text:
                    self.stderr_lines.append(text)
        except Exception:
            pass

    def _send(self, payload):
        body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        frame = b"Content-Length: " + str(len(body)).encode("ascii") + b"\r\n\r\n" + body
        with self.write_lock:
            self.process.stdin.write(frame)
            self.process.stdin.flush()

    def notify(self, method, params):
        self._send({"jsonrpc": "2.0", "method": method, "params": params})

    def request(self, method, params, timeout=20):
        if self.process is None or self.process.poll() is not None:
            raise LspError("JDT LS process is not running")
        self.next_id += 1
        request_id = self.next_id
        self._send({"jsonrpc": "2.0", "id": request_id, "method": method, "params": params})
        deadline = time.monotonic() + timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise LspError(f"LSP request timed out: {method}")
            try:
                message = self.messages.get(timeout=remaining)
            except queue.Empty as exc:
                raise LspError(f"LSP request timed out: {method}") from exc
            if "id" in message and "method" in message:
                self._send({"jsonrpc": "2.0", "id": message["id"], "result": None})
                continue
            if message.get("id") != request_id:
                continue
            if "error" in message:
                raise LspError(f"{method}: {message['error']}")
            return message.get("result")

    def open_document(self, path):
        path = Path(path)
        self.notify("textDocument/didOpen", {
            "textDocument": {
                "uri": path.resolve().as_uri(),
                "languageId": "java",
                "version": 1,
                "text": path.read_text(),
            }
        })

    def start_debug_session(self, timeout=45):
        deadline = time.monotonic() + timeout
        errors = []
        while time.monotonic() < deadline:
            try:
                port = self.request("workspace/executeCommand", {
                    "command": "vscode.java.startDebugSession",
                    "arguments": [],
                }, timeout=max(1, min(8, int(deadline - time.monotonic()))))
                if isinstance(port, int) and port > 0:
                    return port
                errors.append(f"unexpected port result: {port!r}")
            except Exception as exc:
                errors.append(str(exc))
                time.sleep(1.0)
        raise LspError("vscode.java.startDebugSession did not return a port; " + "; ".join(errors[-4:]))

    def stop(self, timeout=12):
        if self.process is None:
            return
        process = self.process
        deadline = time.monotonic() + max(1, int(timeout))
        try:
            if process.poll() is None:
                try:
                    self.request("shutdown", None, timeout=min(5, max(1, int(deadline - time.monotonic()))))
                except Exception:
                    pass
                try:
                    self.notify("exit", None)
                except Exception:
                    pass
                while process.poll() is None and time.monotonic() < deadline:
                    try:
                        process.wait(timeout=min(0.5, max(0.1, deadline - time.monotonic())))
                    except subprocess.TimeoutExpired:
                        pass
                if process.poll() is None:
                    try:
                        os.killpg(process.pid, signal.SIGTERM)
                    except Exception:
                        process.terminate()
                    try:
                        process.wait(timeout=3)
                    except subprocess.TimeoutExpired:
                        try:
                            os.killpg(process.pid, signal.SIGKILL)
                        except Exception:
                            process.kill()
                        process.wait(timeout=3)
        finally:
            self.process = None

    def stderr_tail(self, count=40):
        return self.stderr_lines[-count:]
