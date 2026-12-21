"""Godot subprocesses with private, bounded TCP channels. No public listener."""
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import time

from .directory import encode, instance, require

SCRIPT = "res://scripts/runtime/networked_gameplay/spatial_lab/"
ROOT = Path(__file__).resolve().parents[2]


class Process:
    worker_script = "worker.gd"

    def __init__(self, godot, role, folder, graphics=False, serial=0):
        self.token = instance()
        self.role = role
        self.socket = None
        self.read = None
        self.listener = socket.socket()
        self.listener.bind(("127.0.0.1", 0))
        self.listener.listen(1)
        self.listener.setblocking(False)
        self.started = time.perf_counter()
        self.log = folder / f"{role}-{serial}.log"
        client = role.startswith("P")
        args = [godot, "--path", str(ROOT), "--log-file", str(self.log), "--audio-driver", "Dummy"]
        if client and graphics:
            args += ["--rendering-method", "gl_compatibility", "--resolution", "750x480",
                     "--position", "10,35" if role == "P1" else "770,35"]
        else:
            args += ["--headless"]
        args += ["--script", SCRIPT + ("client.gd" if client else self.worker_script)]
        env = dict(os.environ, LAB_ROLE=role, LAB_TOKEN=self.token,
                   LAB_PORT=str(self.listener.getsockname()[1]), BREAKPOINT_RUNTIME_DISABLED="1")
        with self.log.with_suffix(".stdout").open("wb") as output:
            self.proc = subprocess.Popen(args, env=env, cwd=ROOT, stdout=output,
                                         stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)

    def ready(self):
        if self.socket:
            return True
        if self.proc.poll() is not None or time.perf_counter() - self.started > 35:
            raise RuntimeError(f"Startup failed for {self.role}, see {self.log}")
        try:
            self.socket, _ = self.listener.accept()
        except BlockingIOError:
            return False
        self.listener.close()
        self.socket.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.socket.settimeout(10)
        self.read = self.socket.makefile("rb")
        hello = self.receive()
        require((hello["token"], hello["role"], hello["pid"]) ==
                (self.token, self.role, self.proc.pid), "PROCESS_IDENTITY")
        self.build = hello["build"]
        self.start_ms = round(1000 * (time.perf_counter() - self.started), 2)
        return True

    def wait(self):
        while not self.ready():
            time.sleep(0.004)

    def send(self, op, **fields):
        data = encode(dict(op=op, **fields)).encode()
        self.socket.sendall(struct.pack(">I", len(data)) + data)

    def receive(self):
        header = self.read.read(4)
        if len(header) != 4:
            raise ConnectionError(f"Lost {self.role}, see {self.log}")
        size, = struct.unpack(">I", header)
        require(0 < size <= 16_777_216, "FRAME_SIZE")
        payload = self.read.read(size)
        if len(payload) != size:
            raise ConnectionError(f"Truncated response from {self.role}, see {self.log}")
        msg = json.loads(payload)
        require("error" not in msg, f"{self.role} {msg.get('error')} {self.log}")
        return msg

    def call(self, op, **fields):
        self.send(op, **fields)
        return self.receive()

    def close(self, kill=False):
        self.listener.close()
        if kill and self.proc.poll() is None:
            self.proc.kill()
        if self.socket:
            try:
                if not kill:
                    self.send("stop")
            except OSError:
                pass
            self.read.close()
            self.socket.close()
        try:
            self.proc.wait(timeout=4)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
