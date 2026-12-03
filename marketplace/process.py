"""Process and loopback-port ownership for Python-managed add-on services."""

from __future__ import annotations

import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import time
from pathlib import Path

from runtime import AddonFailure


def _command(pid: int) -> str:
    if sys.platform == "win32":
        shell = "powershell.exe"
        query = f"(Get-CimInstance Win32_Process -Filter 'ProcessId={pid}').CommandLine"
        args = [shell, "-NoProfile", "-NonInteractive", "-Command", query]
    else:
        # /proc first: BusyBox and procps-less images have no `ps -o command=` (LNX-10).
        try:
            raw = Path(f"/proc/{pid}/cmdline").read_bytes()
            if raw:
                return raw.replace(b"\0", b" ").decode("utf-8", "replace").strip()
        except OSError:
            pass
        args = ["ps", "-o", "command=", "-p", str(pid)]
    try:
        result = subprocess.run(args, capture_output=True, text=True, timeout=5, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return result.stdout.strip() if result.returncode == 0 else ""


def split_windows_command(text: str) -> list[str]:
    """A Windows command line split into argv as the C runtime does: the program name runs to the next quote when
    it starts with one, else to the first blank. After it, 2n backslashes before a quote are n backslashes and the
    quote opens or closes a quoted part, 2n+1 are n and a literal quote, a doubled quote inside a quoted part is one
    literal quote, and other backslashes are themselves."""
    argv: list[str] = []
    i, n = 0, len(text)
    while i < n and text[i] in " \t":
        i += 1
    if i >= n:
        return argv
    if text[i] == '"':
        end = text.find('"', i + 1)
        end = n if end < 0 else end
        argv.append(text[i + 1:end])
        i = end + 1
    else:
        start = i
        while i < n and text[i] not in " \t":
            i += 1
        argv.append(text[start:i])
    while True:
        while i < n and text[i] in " \t":
            i += 1
        if i >= n:
            return argv
        word: list[str] = []
        quoted = False
        while i < n and (quoted or text[i] not in " \t"):
            char = text[i]
            if char == "\\":
                start = i
                while i < n and text[i] == "\\":
                    i += 1
                count = i - start
                if i < n and text[i] == '"':
                    word.append("\\" * (count // 2))
                    if count % 2:
                        word.append('"')
                        i += 1
                else:
                    word.append("\\" * count)
            elif char == '"':
                if quoted and i + 1 < n and text[i + 1] == '"':
                    word.append('"')
                    i += 2
                else:
                    quoted = not quoted
                    i += 1
            else:
                word.append(char)
                i += 1
        argv.append("".join(word))


def _darwin_argv(pid: int) -> list[str] | None:
    """The argv the macOS kernel keeps for a process (sysctl KERN_PROCARGS2: argc, the exec path, NUL padding, then
    argc NUL-ended words). None when it cannot be read: another user's process, a process gone, or no ctypes."""
    try:
        import ctypes
        import ctypes.util
        libc = ctypes.CDLL(ctypes.util.find_library("c") or "libc.dylib", use_errno=True)
        mib = (ctypes.c_int * 3)(1, 49, pid)                # CTL_KERN, KERN_PROCARGS2
        size = ctypes.c_size_t(0)
        if libc.sysctl(mib, 3, None, ctypes.byref(size), None, 0) != 0 or size.value < 4:
            return None
        buffer = ctypes.create_string_buffer(size.value)
        if libc.sysctl(mib, 3, buffer, ctypes.byref(size), None, 0) != 0:
            return None
    except (ImportError, OSError, AttributeError, ValueError):
        return None
    raw = buffer.raw[:size.value]
    argc = int.from_bytes(raw[:4], sys.byteorder)
    at = raw.find(b"\0", 4)                                 # the end of the exec path
    if at < 0:
        return None
    while at < len(raw) and raw[at] == 0:
        at += 1
    words = raw[at:].split(b"\0")
    if argc <= 0 or len(words) < argc:
        return None
    return [word.decode("utf-8", "replace") for word in words[:argc]]


def command_argv(pid: int) -> list[str] | None:
    """A process's argv word for word, not its command line joined with spaces (a path with a space in it is one
    word): /proc/<pid>/cmdline on Linux, the kernel's copy on macOS, the command line split as the C runtime does on
    Windows. None when it cannot be read."""
    if sys.platform == "win32":
        command = _command(pid)
        return split_windows_command(command) if command else None
    if sys.platform == "darwin":
        return _darwin_argv(pid)
    try:
        raw = Path(f"/proc/{pid}/cmdline").read_bytes()
    except OSError:
        return None
    if not raw:
        return None
    return [word.decode("utf-8", "replace") for word in raw.rstrip(b"\0").split(b"\0")]


_WINDOWS_LISTENING: set[int] | None = None

# The foreign address netstat prints for a listening socket: no peer yet. A connection always has a real one there.
_NO_PEER = ("0.0.0.0:0", "[::]:0", "*:*")


def netstat_listeners(text: str) -> dict[int, set[int]]:
    """The listening TCP sockets in Windows ``netstat -ano -p TCP`` output, as {port: {pid}}. The state column is
    printed in the Windows display language (LISTENING, ABHÖREN, ÉCOUTE, ...), so it is never read: a listener is
    the TCP row whose foreign address has no peer (WIN-02). Matching the English word saw no listener at all on a
    German Windows, so a login-started dash-server was never stopped by an update or by exakit stop."""
    found: dict[int, set[int]] = {}
    for line in text.splitlines():
        parts = line.split()
        if len(parts) < 4 or parts[0].upper() != "TCP" or parts[2] not in _NO_PEER:
            continue
        tail = parts[1].rsplit(":", 1)[-1]
        if not tail.isdigit():
            continue
        pids = found.setdefault(int(tail), set())
        if len(parts) >= 5 and parts[-1].isdigit():
            pids.add(int(parts[-1]))
    return found


def windows_listening(port: int) -> bool:
    """Inside WSL, is a WINDOWS program listening on this port? Windows' localhost is where the printed URL is
    opened, and a Windows-side listener there wins over the distro's forwarded one, so a port only free inside the
    distro is not free (WSL-04). Read once per run from netstat.exe; False outside WSL or when Windows cannot be asked."""
    global _WINDOWS_LISTENING
    if not (os.environ.get("WSL_DISTRO_NAME") or os.environ.get("WSL_INTEROP")):
        return False
    if _WINDOWS_LISTENING is None:
        _WINDOWS_LISTENING = set()
        netstat = shutil.which("netstat.exe")
        if netstat:
            try:
                # errors="replace": the state word comes in the console code page (ABHÖREN), not UTF-8.
                out = subprocess.run([netstat, "-ano", "-p", "TCP"], capture_output=True, text=True,
                                     errors="replace", timeout=15, check=False).stdout
            except (OSError, subprocess.TimeoutExpired):
                out = ""
            _WINDOWS_LISTENING = set(netstat_listeners(out or ""))
    return port in _WINDOWS_LISTENING


def listener_pids(port: int) -> set[int]:
    if not 1 <= port <= 65535:
        raise AddonFailure(f"invalid port: {port}")
    if sys.platform == "win32":
        try:
            result = subprocess.run(["netstat", "-ano", "-p", "TCP"], capture_output=True, text=True,
                                    errors="replace", timeout=5, check=False)
        except (OSError, subprocess.TimeoutExpired):
            return set()
        return netstat_listeners(result.stdout or "").get(port, set())
    if sys.platform == "darwin" and subprocess.run(["which", "lsof"], capture_output=True).returncode == 0:
        args = ["lsof", "-nP", f"-iTCP:{port}", "-sTCP:LISTEN", "-t"]
        pattern = re.compile(r"^\s*(\d+)\s*$")
    else:
        args = ["ss", "-lntp"]
        pattern = re.compile(r"^.*:" + str(port) + r"\s+.*pid=(\d+)")
    try:
        result = subprocess.run(args, capture_output=True, text=True, timeout=5, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return set()
    return {int(match.group(1)) for line in result.stdout.splitlines() if (match := pattern.search(line))}


def port_open(port: int) -> bool:
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1):
            return True
    except OSError:
        return False


def _creation(pid: int) -> str:
    if sys.platform == "win32":
        # CIM CreationDate is stable across PID reuse and needs no extra Python
        # dependency in the base environment.
        query = f"(Get-CimInstance Win32_Process -Filter 'ProcessId={pid}').CreationDate.ToString('o')"
        args = ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", query]
    else:
        args = ["ps", "-o", "lstart=", "-p", str(pid)]
    try:
        result = subprocess.run(args, capture_output=True, text=True, timeout=5, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return ""
    return result.stdout.strip() if result.returncode == 0 else ""


class ManagedProcess:
    def __init__(self, pidfile: Path, log: Path, marker: Path):
        self.pidfile = pidfile
        self.log = log
        self.marker = marker
        self._process: subprocess.Popen | None = None

    def owned_pids(self, port: int) -> set[int]:
        marker = str(self.marker)
        return {pid for pid in listener_pids(port) if marker in _command(pid)}

    def recorded_pid(self) -> int | None:
        try:
            doc = json.loads(self.pidfile.read_text(encoding="utf-8"))
            pid = int(doc["pid"])
            if pid > 0 and doc["created"] == _creation(pid) and str(self.marker) in _command(pid):
                return pid
        except (OSError, ValueError, KeyError, TypeError):
            pass
        return None

    def status(self, port: int) -> str:
        listening = listener_pids(port)
        ours = {pid for pid in listening if str(self.marker) in _command(pid)}
        if ours:
            return "running"
        if listening:
            return f"stopped (port {port} is held by another process: pid {min(listening)})"
        if port_open(port):
            # No listener could be listed (lsof/ss missing or too slow) but the port answers: it is
            # ours when the process this record started is still alive.
            if self.recorded_pid() is not None:
                return "running"
            return f"stopped (port {port} is busy; owner could not be verified)"
        return "stopped"

    def start(self, command: list[str], port: int, *, seconds: int = 60) -> None:
        state = self.status(port)
        if state == "running":
            return
        if state != "stopped":
            raise AddonFailure(state)
        self.pidfile.parent.mkdir(parents=True, exist_ok=True)
        self.log.parent.mkdir(parents=True, exist_ok=True)
        with self.log.open("a", encoding="utf-8") as output:
            kwargs = ({"creationflags": subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP}
                      if sys.platform == "win32" else {"start_new_session": True})
            process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT,
                                       close_fds=True, **kwargs)
        self._process = process
        created = _creation(process.pid)
        if not created:
            process.terminate()
            raise AddonFailure("Could not record the service process start time")
        self.pidfile.write_text(json.dumps({"pid": process.pid, "created": created}) + "\n", encoding="utf-8")
        deadline = time.monotonic() + seconds
        state = "starting"
        while time.monotonic() < deadline:
            state = self.status(port)
            if state == "running":
                return
            if process.poll() is not None:
                # Ours ended. Another starter may have brought the same service up at the same moment: the login
                # service the kit registers starts it when it is (re)loaded, and the one that loses that race exits
                # because the port or the workspace is taken (seen on a real install: Dash Server was running, and
                # the add-on step said it did not start). The service asked for is up, whoever started it.
                if self._another_started(port):
                    return
                state = f"exited with code {process.returncode}"
                break
            time.sleep(1)
        self.stop(port)
        # The state, never a log line: a service log can hold an access token (Jupyter writes one).
        raise AddonFailure(f"Service did not start on port {port} ({state}). See {self.log}")

    def _another_started(self, port: int, seconds: float = 10) -> bool:
        """True when this service is listening on ``port`` within ``seconds``, though the process started here
        ended: another starter's process of the same service (the marker in its command) holds the port."""
        deadline = time.monotonic() + seconds
        while True:
            if self.owned_pids(port):
                return True
            if time.monotonic() >= deadline:
                return False
            time.sleep(0.5)

    def stop(self, port: int) -> None:
        pids = self.owned_pids(port)
        recorded = self.recorded_pid()
        if recorded:
            pids.add(recorded)
        for pid in pids:
            try:
                if sys.platform == "win32":
                    subprocess.run(["taskkill", "/PID", str(pid), "/T"], capture_output=True, timeout=10, check=False)
                else:
                    os.kill(pid, signal.SIGTERM)
            except (OSError, subprocess.TimeoutExpired):
                pass
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline and any(_command(pid) for pid in pids):
            if self._process is not None:
                self._process.poll()  # reap our own child, or ps keeps listing it until the deadline
            time.sleep(0.2)
        for pid in pids:
            if _command(pid) and str(self.marker) in _command(pid):
                try:
                    if sys.platform == "win32":
                        subprocess.run(["taskkill", "/PID", str(pid), "/T", "/F"], capture_output=True,
                                       timeout=10, check=False)
                    else:
                        os.kill(pid, signal.SIGKILL)
                except (OSError, subprocess.TimeoutExpired):
                    pass
        self.pidfile.unlink(missing_ok=True)
        if self._process is not None:
            try:
                self._process.wait(timeout=1)
            except subprocess.TimeoutExpired:
                pass
            self._process = None
