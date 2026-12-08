#!/usr/bin/env python3
"""Mock DAP adapter for the vim9debug behaviour tests.

It speaks the Debug Adapter Protocol over stdio (default) or TCP (--tcp) and is
deliberately hostile about framing so the client's Content-Length decoder is
exercised:

  --split        write every frame in two chunks (half packet)
  --coalesce     write the post-configuration event burst as one chunk
                 (coalesced packets)
  --reverse-request  send a runInTerminal request to the client and record the
                 answer (must be a response with success=false)
  --trace FILE   append {"dir": "recv"|"send", "msg": ...} JSON lines

The adapter state machine mirrors a real debugger closely enough for the hook
chain: initialize -> initialized -> launch -> configurationDone -> stopped,
with threads / stackTrace / scopes / variables / evaluate / setVariable /
readMemory handlers behind it.
"""

import argparse
import base64
import json
import os
import socket
import sys
import tempfile
import time


class Transport:
    def __init__(self, reader, writer, split=False):
        self.reader = reader
        self.writer = writer
        self.split = split

    def read_message(self):
        headers = {}
        while True:
            line = self.reader.readline()
            if not line:
                return None
            text = line.decode("latin-1").strip()
            if text == "":
                break
            key, _, value = text.partition(":")
            headers[key.strip().lower()] = value.strip()
        try:
            length = int(headers.get("content-length", "0"))
        except ValueError:
            return None
        if length <= 0:
            return None
        body = self.reader.read(length)
        if body is None or len(body) < length:
            return None
        return json.loads(body.decode("utf-8"))

    def write_raw(self, data):
        if self.split and len(data) > 8:
            cut = max(1, len(data) // 2)
            self.writer.write(data[:cut])
            self.writer.flush()
            time.sleep(0.01)
            self.writer.write(data[cut:])
            self.writer.flush()
            return
        self.writer.write(data)
        self.writer.flush()

    def send_many(self, messages):
        blob = b""
        for message in messages:
            body = json.dumps(message, separators=(",", ":")).encode("utf-8")
            blob += b"Content-Length: %d\r\n\r\n" % len(body) + body
        self.write_raw(blob)


class MockAdapter:
    def __init__(self, options, transport, trace_path, source_path):
        self.options = options
        self.transport = transport
        self.trace_path = trace_path
        self.source_path = source_path
        self.seq = 0
        self.stopped = False
        self.variables = {
            1000: [
                {"name": "x", "value": "1", "type": "int", "variablesReference": 0},
                {"name": "arr", "value": "[10, 20, 30]", "type": "list",
                 "variablesReference": 2000, "evaluateName": "arr"},
                {"name": "obj", "value": "{k: v}", "type": "dict",
                 "variablesReference": 2001, "evaluateName": "obj"},
                {"name": "ptr", "value": "0x1000", "type": "void *",
                 "variablesReference": 0, "memoryReference": "0x1000"},
            ],
            1001: [
                {"name": "g", "value": "42", "type": "int", "variablesReference": 0},
            ],
            2000: [
                {"name": "0", "value": "10", "type": "int", "variablesReference": 0},
                {"name": "1", "value": "20", "type": "int", "variablesReference": 0},
                {"name": "2", "value": "30", "type": "int", "variablesReference": 0},
            ],
            2001: [
                {"name": "k", "value": '"v"', "type": "str", "variablesReference": 0},
            ],
        }

    # ---------------------------------------------------------------- plumbing
    def next_seq(self):
        self.seq += 1
        return self.seq

    def trace(self, direction, payload):
        if not self.trace_path:
            return
        try:
            with open(self.trace_path, "a") as handle:
                handle.write(json.dumps({"dir": direction, "msg": payload}) + "\n")
        except OSError:
            pass

    def send(self, message):
        self.trace("send", message)
        self.transport.send_many([message])

    def respond(self, request, body=None):
        response = {
            "seq": self.next_seq(),
            "type": "response",
            "request_seq": request.get("seq", 0),
            "success": True,
            "command": request.get("command", ""),
        }
        if body is not None:
            response["body"] = body
        self.send(response)

    def fail(self, request, message):
        self.send({
            "seq": self.next_seq(),
            "type": "response",
            "request_seq": request.get("seq", 0),
            "success": False,
            "command": request.get("command", ""),
            "message": message,
            "body": {"error": {"id": 1, "format": message, "message": message}},
        })

    def event(self, name, body=None):
        message = {"seq": self.next_seq(), "type": "event", "event": name}
        if body is not None:
            message["body"] = body
        return message

    # ------------------------------------------------------------------ frames
    def stack_frames(self):
        return [
            {
                "id": 100,
                "name": "main",
                "line": 10,
                "column": 1,
                "source": {"name": os.path.basename(self.source_path),
                           "path": self.source_path},
            },
            {
                "id": 101,
                "name": "inner",
                "line": 20,
                "column": 5,
                "source": {"name": os.path.basename(self.source_path),
                           "path": self.source_path},
            },
        ]

    # ---------------------------------------------------------------- handlers
    def handle(self, request):
        command = request.get("command", "")
        handler = getattr(self, "on_" + command, None)
        if handler is None:
            self.fail(request, "unsupported request: " + command)
            return
        handler(request)

    def on_initialize(self, request):
        self.respond(request, {
            "supportsConfigurationDoneRequest": True,
            "supportsSetVariable": True,
            "supportsFunctionBreakpoints": True,
            "supportsReadMemoryRequest": True,
            "supportsTerminateRequest": True,
        })
        self.send(self.event("initialized"))
        if self.options.reverse_request:
            self.send({
                "seq": self.next_seq(),
                "type": "request",
                "command": "runInTerminal",
                "arguments": {"kind": "integrated", "title": "mock"},
            })

    def on_launch(self, request):
        self.respond(request)
        if self.options.stop_on_launch:
            pass

    def on_attach(self, request):
        self.respond(request)

    def on_configurationDone(self, request):
        self.respond(request)
        burst = [
            self.event("output", {"category": "console", "output": "mock console ready\n"}),
            self.event("output", {"category": "stdout", "output": "hello from stdout\n"}),
            self.event("output", {"category": "stderr", "output": "warning from stderr\n"}),
            self.event("stopped", {"reason": "breakpoint", "threadId": 1,
                                   "allThreadsStopped": True,
                                   "hitBreakpointIds": [1]}),
        ]
        if self.options.coalesce:
            # One write with four frames: the client must split them itself.
            for message in burst:
                self.trace("send", message)
            self.transport.send_many(burst)
        else:
            for message in burst:
                self.send(message)

    def on_setBreakpoints(self, request):
        requested = request.get("arguments", {}).get("breakpoints", [])
        verified = []
        for index, breakpoint in enumerate(requested):
            verified.append({
                "id": index + 1,
                "verified": True,
                "line": breakpoint.get("line", 0),
                "source": request.get("arguments", {}).get("source", {}),
            })
        self.respond(request, {"breakpoints": verified})

    def on_setFunctionBreakpoints(self, request):
        requested = request.get("arguments", {}).get("breakpoints", [])
        self.respond(request, {
            "breakpoints": [{"verified": True, "line": 1} for _ in requested],
        })

    def on_setExceptionBreakpoints(self, request):
        self.respond(request, {})

    def on_threads(self, request):
        self.respond(request, {"threads": [
            {"id": 1, "name": "main"},
            {"id": 2, "name": "worker"},
        ]})

    def on_stackTrace(self, request):
        self.respond(request, {"stackFrames": self.stack_frames(), "totalFrames": 2})

    def on_scopes(self, request):
        self.respond(request, {"scopes": [
            {"name": "Locals", "variablesReference": 1000, "expensive": False},
            {"name": "Globals", "variablesReference": 1001, "expensive": True},
        ]})

    def on_variables(self, request):
        reference = request.get("arguments", {}).get("variablesReference", 0)
        self.respond(request, {"variables": self.variables.get(reference, [])})

    def _find(self, reference, name):
        for variable in self.variables.get(reference, []):
            if variable.get("name") == name:
                return variable
        return None

    def on_evaluate(self, request):
        arguments = request.get("arguments", {})
        expression = arguments.get("expression", "")
        if expression == "boom":
            self.fail(request, "boom failed on purpose")
            return
        if expression in ("1 + 1",):
            self.respond(request, {"result": "2", "type": "int",
                                   "variablesReference": 0})
            return
        if expression == "arr":
            self.respond(request, {"result": "[10, 20, 30]", "type": "list",
                                   "variablesReference": 2000})
            return
        variable = self._find(1000, expression)
        if variable is not None:
            self.respond(request, {"result": variable.get("value", ""),
                                   "type": variable.get("type", ""),
                                   "variablesReference":
                                       variable.get("variablesReference", 0)})
            return
        self.respond(request, {"result": expression, "type": "expr",
                               "variablesReference": 0})

    def on_setVariable(self, request):
        arguments = request.get("arguments", {})
        reference = arguments.get("variablesReference", 0)
        name = arguments.get("name", "")
        new_value = arguments.get("value", "")
        variable = self._find(reference, name)
        if variable is None:
            self.fail(request, "unknown variable: " + name)
            return
        variable["value"] = new_value
        self.respond(request, {"value": new_value, "type": variable.get("type", ""),
                               "variablesReference": 0})

    def on_readMemory(self, request):
        data = base64.b64encode(b"hello world").decode("ascii")
        self.respond(request, {"address": "0x1000", "data": data})

    def on_continue(self, request):
        self.stopped = False
        self.respond(request, {"allThreadsContinued": True})

    def on_next(self, request):
        self.respond(request, {})

    def on_stepIn(self, request):
        self.respond(request, {})

    def on_stepOut(self, request):
        self.respond(request, {})

    def on_pause(self, request):
        self.respond(request, {})

    def on_disconnect(self, request):
        self.respond(request, {})
        self.options.finished = True

    # -------------------------------------------------------------------- loop
    def run(self):
        while not self.options.finished:
            message = self.transport.read_message()
            if message is None:
                break
            self.trace("recv", message)
            if message.get("type") == "response":
                # Answer to our reverse request; nothing else to do.
                continue
            if message.get("type") == "request":
                self.handle(message)
        return 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--tcp", type=int, default=None,
                        help="listen on 127.0.0.1:PORT (0 picks a free port)")
    parser.add_argument("--port-file", default=None)
    parser.add_argument("--split", action="store_true")
    parser.add_argument("--coalesce", action="store_true")
    parser.add_argument("--reverse-request", action="store_true")
    parser.add_argument("--stop-on-launch", action="store_true")
    parser.add_argument("--trace", default=None)
    parser.add_argument("--source", default=None)
    options = parser.parse_args()
    options.finished = False

    server = None
    if options.tcp is None:
        reader = sys.stdin.buffer
        writer = sys.stdout.buffer
    else:
        server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        server.bind(("127.0.0.1", options.tcp))
        server.listen(1)
        port = server.getsockname()[1]
        if options.port_file:
            with open(options.port_file, "w") as handle:
                handle.write(str(port))
        if not options.port_file:
            print(f"listening on {port}", flush=True)
        server.settimeout(30)
        connection, _ = server.accept()
        reader = connection.makefile("rb")
        writer = connection.makefile("wb")

    if options.source is None:
        options.source = os.path.join(tempfile.gettempdir(), "vim9debug_mock",
                                      "main.py")

    transport = Transport(reader, writer, split=options.split)
    adapter = MockAdapter(options, transport, options.trace, options.source)
    try:
        return adapter.run()
    except (BrokenPipeError, ConnectionResetError):
        return 0
    finally:
        if server is not None:
            server.close()


if __name__ == "__main__":
    sys.exit(main())
