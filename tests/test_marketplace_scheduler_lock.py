"""One Exasol Scheduler supervisor per home (scheduler_launcher.py, ONE SUPERVISOR PER HOME).

Issue #65: on macOS the marketplace install started one supervisor through validate and launchd started a second
from the login entry it had just loaded, so every task ran twice. The launcher now holds an exclusive OS lock for its
whole life: a second copy says so and exits 0, a copy started after the first one ended runs, and the engine the
supervisor starts never holds the lock."""

from __future__ import annotations

import contextlib
import errno
import io
import json
import os
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
MARKETPLACE = ROOT / "marketplace"
sys.path.insert(0, str(MARKETPLACE))
import scheduler_launcher  # noqa: E402

ALREADY = "exasol-scheduler is already running, so this copy exits and starts no second engine."

# Hold the lock in another process until stdin closes: a supervisor that is running.
HOLDER = ("import sys; from pathlib import Path; sys.path.insert(0, sys.argv[1]); import scheduler_launcher as s; "
          "fd = s.single_instance(Path(sys.argv[2])); print('held' if fd is not None else 'refused', flush=True); "
          "sys.stdin.read()")
# The launcher, as every start path runs it, but with no wait for a supervisor that is shutting down.
LAUNCH = ("import sys; sys.path.insert(0, sys.argv[1]); import scheduler_launcher as s; s.LOCK_WAIT = 0; "
          "sys.argv = ['scheduler_launcher.py'] + sys.argv[2:]; raise SystemExit(s.main())")


class SchedulerLockTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.home = self.root / "sched"
        self.home.mkdir()
        self.processes: list[subprocess.Popen] = []

    def tearDown(self) -> None:
        for process in self.processes:
            if process.poll() is None:
                process.kill()
            process.wait(timeout=10)
            for stream in (process.stdin, process.stdout):
                if stream:
                    stream.close()
        self.temp.cleanup()

    def _spawn(self, *argv: str, **kwargs) -> subprocess.Popen:
        process = subprocess.Popen([sys.executable, *argv], **kwargs)
        self.processes.append(process)
        return process

    def _holder(self) -> subprocess.Popen:
        holder = self._spawn("-c", HOLDER, str(MARKETPLACE), str(self.home), stdin=subprocess.PIPE,
                             stdout=subprocess.PIPE, text=True)
        self.assertEqual("held", holder.stdout.readline().strip())
        return holder

    def _launcher_args(self, manifest: Path, engine: Path) -> list[str]:
        credential = self.root / "pw"
        credential.write_text("secret", encoding="utf-8")
        return [str(self.home), str(engine), str(manifest), str(credential)]

    def test_a_second_copy_exits_0_and_says_so_while_the_first_holds_the_lock(self) -> None:
        holder = self._holder()
        manifest = self.root / "manifest.json"
        manifest.write_text(json.dumps({"runtime": {"dsn": "127.0.0.1:9"}}), encoding="utf-8")
        second = subprocess.run([sys.executable, "-c", LAUNCH, str(MARKETPLACE),
                                 *self._launcher_args(manifest, self.root / "engine")],
                                capture_output=True, text=True, timeout=30)
        self.assertEqual(0, second.returncode, second.stderr)
        self.assertEqual(ALREADY, second.stdout.strip())
        self.assertNotIn(";", second.stdout)
        # The second copy left the running supervisor's state alone.
        self.assertIsNone(scheduler_launcher.single_instance(self.home), "the first copy still holds the lock")
        # Once the first supervisor ends, however it ends, the OS lets the lock go: a new one starts.
        holder.kill()
        holder.wait(timeout=10)
        fd = scheduler_launcher.single_instance(self.home, wait=5)
        self.assertIsNotNone(fd, "the lock outlived the process that held it")
        scheduler_launcher.release(fd)

    def test_a_copy_waits_for_a_supervisor_that_is_shutting_down(self) -> None:
        # A stop followed by a start (or launchctl unload then load): the old supervisor still holds the lock for a
        # moment when the new one starts. The new one waits for it rather than exiting and leaving none running.
        holder = self._holder()
        threading.Timer(1.5, holder.stdin.close).start()     # the old supervisor ends 1.5s later
        started = time.monotonic()
        fd = scheduler_launcher.single_instance(self.home, wait=scheduler_launcher.LOCK_WAIT)
        self.assertIsNotNone(fd)
        self.assertGreaterEqual(time.monotonic() - started, 1)
        scheduler_launcher.release(fd)

    def test_the_lock_descriptor_is_not_inheritable(self) -> None:
        fd = scheduler_launcher.single_instance(self.home)
        self.assertIsNotNone(fd)
        try:
            self.assertFalse(os.get_inheritable(fd))
        finally:
            scheduler_launcher.release(fd)

    @unittest.skipIf(os.name == "nt", "the engine stand-in is a shell script")
    def test_an_engine_left_behind_does_not_hold_the_lock(self) -> None:
        # A database stand-in: a listening socket answers the supervisor's reachability check.
        database = socket.socket()
        database.bind(("127.0.0.1", 0))
        database.listen(16)
        self.addCleanup(database.close)
        manifest = self.root / "manifest.json"
        manifest.write_text(json.dumps({"runtime": {"dsn": f"127.0.0.1:{database.getsockname()[1]}"}}),
                            encoding="utf-8")
        engine = self.root / "engine"
        started = self.root / "engine.pid"
        engine.write_text(f"#!/bin/sh\necho $$ > '{started}'\nexec sleep 300\n", encoding="utf-8")
        engine.chmod(0o755)
        args = self._launcher_args(manifest, engine)
        first = self._spawn(str(MARKETPLACE / "scheduler_launcher.py"), *args, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, start_new_session=True)
        for _ in range(100):
            if started.is_file() and started.read_text().strip():
                break
            time.sleep(0.1)
        engine_pid = int(started.read_text().strip())
        self.addCleanup(lambda: _kill(engine_pid))
        # While the first supervisor runs, a second copy refuses.
        second = subprocess.run([sys.executable, "-c", LAUNCH, str(MARKETPLACE), *args],
                                capture_output=True, text=True, timeout=30)
        self.assertEqual((0, ALREADY), (second.returncode, second.stdout.strip()))
        # The supervisor dies outright and its engine lives on: the engine never held the lock, so a new
        # supervisor can take it.
        first.kill()
        first.wait(timeout=10)
        self.assertTrue(_alive(engine_pid), "the engine stand-in outlived its supervisor")
        fd = scheduler_launcher.single_instance(self.home, wait=5)
        self.assertIsNotNone(fd, "the engine child inherited the supervisor's lock")
        scheduler_launcher.release(fd)

    @unittest.skipIf(os.name == "nt", "flock is the macOS and Linux lock")
    def test_a_file_system_that_cannot_lock_runs_without_the_guard(self) -> None:
        # ENOLCK: an NFS home without lockd. Not "already running": the supervisor runs, at once, and the reason is
        # said on its own output (the add-on's log), never as the already-running line.
        err = io.StringIO()
        started = time.monotonic()
        with mock.patch.object(scheduler_launcher.fcntl, "flock", side_effect=OSError(errno.ENOLCK, "No locks available")), \
                contextlib.redirect_stderr(err):
            fd = scheduler_launcher.single_instance(self.home, 5)
        self.assertEqual(fd, scheduler_launcher.UNGUARDED)
        self.assertLess(time.monotonic() - started, 2, "an error that is not a held lock is not waited on")
        self.assertIn("ENOLCK", err.getvalue())
        self.assertIn("without the one-supervisor guard", err.getvalue())
        scheduler_launcher.release(fd)  # nothing to let go of
        out, ran = io.StringIO(), []
        argv = ["scheduler_launcher.py", str(self.home), "engine", "manifest", "credential"]
        with mock.patch.object(scheduler_launcher.fcntl, "flock", side_effect=OSError(errno.ENOSYS, "Function not implemented")), \
                mock.patch.object(scheduler_launcher, "supervise", side_effect=lambda args: ran.append(args) or 0), \
                mock.patch.object(sys, "argv", argv), contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(scheduler_launcher.main(), 0)
        self.assertEqual(len(ran), 1, "the supervisor ran")
        self.assertNotIn(ALREADY, out.getvalue())

    @unittest.skipIf(os.name == "nt", "flock is the macOS and Linux lock")
    def test_only_a_held_lock_counts_as_another_supervisor(self) -> None:
        for code in (errno.EWOULDBLOCK, errno.EAGAIN, errno.EACCES):
            with mock.patch.object(scheduler_launcher.fcntl, "flock", side_effect=OSError(code, "held")):
                self.assertIsNone(scheduler_launcher.single_instance(self.home, 0), errno.errorcode[code])
        self.assertIn(errno.EDEADLK, scheduler_launcher.LOCK_HELD, "msvcrt.locking's held error on Windows")


# A 0.3.1 supervisor: no lock; it runs its engine and, on SIGTERM, stops the engine and exits. Its command line names
# scheduler_launcher.py and the home, as the real one does; the engine's names the engine.
OLD_SUPERVISOR = ("import signal, subprocess, sys, time; "
                  "engine = subprocess.Popen(['/bin/sh', '-c', 'exec sleep 300', sys.argv[2]]); "
                  "signal.signal(signal.SIGTERM, lambda *a: (engine.terminate(), engine.wait(), sys.exit(0))); "
                  "print(engine.pid, flush=True); time.sleep(300)")


@unittest.skipIf(os.name == "nt", "the supervisor stand-ins are POSIX processes")
class UpdateFromBeforeTheLockTest(unittest.TestCase):
    """UPD-01: a kit updated from 0.3.1 with exasol-scheduler running from the old launcher (two supervisors, no
    lock). The add-on says it needs an update, and the update's start stops every supervisor of the home, not only
    the recorded one, with their engines, and starts one."""

    def setUp(self) -> None:
        from addons import exasol_scheduler as scheduler
        from runtime import KitContext, Manifest
        self.scheduler = scheduler
        self.temp = tempfile.TemporaryDirectory()
        kit = Path(self.temp.name) / "kit"
        kit.mkdir()
        store = Manifest(kit / "manifest.json")
        store.path.write_text(json.dumps({"runtime": {"dsn": "127.0.0.1:8563"}}))
        store.set_many({"components.exasol_scheduler.version": "0.4.1",
                        "components.exasol_scheduler.ownership": "kit"})
        self.ctx = KitContext(ROOT, kit, Path(self.temp.name) / "bin", store, Path("uv"))
        self.home, launcher, self.engine, _, _ = scheduler.paths(self.ctx)
        self.engine.parent.mkdir(parents=True)
        self.engine.write_text("engine", encoding="utf-8")
        launcher.parent.mkdir(parents=True, exist_ok=True)
        launcher.write_text("launcher", encoding="utf-8")
        python = scheduler.venv_python(self.home / "python")
        python.parent.mkdir(parents=True)
        python.touch()
        self.processes: list[subprocess.Popen] = []
        self.pids: list[int] = []

    def tearDown(self) -> None:
        for process in self.processes:
            if process.poll() is None:
                process.kill()
            process.wait(timeout=10)
            if process.stdout:
                process.stdout.close()
        for pid in self.pids:
            _kill(pid)
        self.temp.cleanup()

    def _old_supervisor(self, home: Path | None = None) -> tuple[int, int]:
        # Run as the real one is: [python, <kit>/marketplace/scheduler_launcher.py, home, engine, manifest, credential].
        script = Path(self.temp.name) / "old kit" / "marketplace" / "scheduler_launcher.py"
        script.parent.mkdir(parents=True, exist_ok=True)
        script.write_text(OLD_SUPERVISOR, encoding="utf-8")
        process = subprocess.Popen([sys.executable, str(script), str(home or self.home), str(self.engine), "manifest",
                                    "credential"], stdout=subprocess.PIPE, text=True, start_new_session=True)
        self.processes.append(process)
        engine = int(process.stdout.readline().strip())
        self.pids.append(engine)
        return process.pid, engine

    def _bystander(self, *argv: str) -> subprocess.Popen:
        process = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)", *argv],
                                   start_new_session=True)
        self.processes.append(process)
        return process

    def test_only_this_homes_supervisors_are_matched_by_their_argv(self) -> None:
        """SEC-09, UPD-06: a command that names the script and the home (a user's grep), and the supervisor of a home
        whose path ends with this one (a kit on a mounted backup), are neither stopped nor counted."""
        scheduler = self.scheduler
        own, _ = self._old_supervisor()
        nested = Path(self.temp.name) / "Volumes" / "old" / str(self.home).lstrip("/")
        other, other_engine = self._old_supervisor(nested)
        grep = self._bystander("grep", "-rn", "scheduler_launcher.py", str(self.home))
        lookalike = self._bystander(str(MARKETPLACE / "scheduler_launcher.py"), str(self.home))
        time.sleep(0.3)
        self.assertEqual({own}, scheduler._supervisor_pids(self.ctx))
        with mock.patch.object(scheduler, "_legacy_pids", return_value=set()):
            scheduler.stop(self.ctx)
        for _ in range(50):
            if self.processes[0].poll() is not None:
                break
            time.sleep(0.1)
        self.assertIsNotNone(self.processes[0].poll(), "this home's supervisor was stopped")
        self.assertIsNone(self.processes[1].poll(), "the other home's supervisor runs on")
        self.assertTrue(_alive(other_engine), "and so does its engine")
        self.assertIsNone(grep.poll(), "the grep naming the script and the home runs on")
        self.assertIsNone(lookalike.poll(), "a python -c naming the script and the home runs on")

    def test_a_supervisor_is_its_argv_word_for_word(self) -> None:
        is_supervisor = self.scheduler._is_supervisor
        home = Path("/Users/a b/.exasol-starter-kit/exasol-scheduler")
        script = "/Users/a b/.exasol-starter-kit/kit/marketplace/scheduler_launcher.py"
        python = "/Users/a b/.exasol-starter-kit/exasol-scheduler/python/bin/python3"
        self.assertTrue(is_supervisor([python, script, str(home), "engine", "manifest", "credential"], home))
        self.assertTrue(is_supervisor(["/x/Python.app/Contents/MacOS/Python", script, str(home)], home))
        self.assertFalse(is_supervisor([python, script, "/Volumes/bk" + str(home), "engine"], home))
        self.assertFalse(is_supervisor([python, script, str(home) + "-old", "engine"], home))
        self.assertFalse(is_supervisor([python, script, str(home) + "/libexec", "engine"], home))
        self.assertFalse(is_supervisor(["grep", "-rn", "scheduler_launcher.py", str(home)], home))
        self.assertFalse(is_supervisor(["vim", script, str(home)], home))
        self.assertFalse(is_supervisor([python, "-c", "pass", script, str(home)], home))
        self.assertFalse(is_supervisor([python, "/x/scheduler_launcher.py", str(home)], home))
        self.assertFalse(is_supervisor(None, home))
        self.assertFalse(is_supervisor([python, script], home))

    def test_a_windows_supervisor_matches_its_home_in_any_case(self) -> None:
        home = Path("/h")
        with mock.patch.object(self.scheduler.os, "name", "nt"):
            argv = [r"C:\Kit\python\python.exe", r"C:\Kit\marketplace\scheduler_launcher.py", r"C:\Users\A\Sched"]
            self.assertTrue(self.scheduler._is_supervisor(argv, r"c:\users\a\sched"))
            self.assertFalse(self.scheduler._is_supervisor(argv, r"D:\bk\Users\A\Sched"))

    def test_two_old_supervisors_are_replaced_by_one(self) -> None:
        scheduler = self.scheduler
        first, first_engine = self._old_supervisor()
        second, second_engine = self._old_supervisor()
        for _ in range(50):
            if len(scheduler._legacy_pids(self.ctx)) >= 2:
                break
            time.sleep(0.1)
        self.assertEqual({first, second}, scheduler._supervisor_pids(self.ctx))
        self.assertTrue(scheduler._running(self.ctx))
        self.assertTrue(scheduler.needs_update(self.ctx), "a scheduler running with no lock held needs the update")
        started = []
        real_popen = subprocess.Popen

        def popen(command, **kwargs):
            if str(MARKETPLACE / "scheduler_launcher.py") not in command:
                return real_popen(command, **kwargs)        # pgrep, ps: the real ones
            started.append(command)
            return mock.Mock(pid=4242, **{"poll.return_value": None})

        with mock.patch.object(scheduler.subprocess, "Popen", side_effect=popen), \
                mock.patch.object(scheduler, "_write_launcher"), \
                mock.patch.object(scheduler, "_creation", return_value="t"):
            scheduler.start(self.ctx)
        for pid in (first, second, first_engine, second_engine):
            for _ in range(50):
                if not _alive(pid) or pid in (first, second) and self.processes[[first, second].index(pid)].poll() is not None:
                    break
                time.sleep(0.1)
        self.assertIsNotNone(self.processes[0].poll(), "the recorded-or-not first supervisor was stopped")
        self.assertIsNotNone(self.processes[1].poll(), "the login entry's supervisor nothing recorded was stopped")
        self.assertFalse(_alive(first_engine) or _alive(second_engine), "their engines were stopped")
        self.assertEqual(1, len(started), "one supervisor was started")
        self.assertIn(str(MARKETPLACE / "scheduler_launcher.py"), started[0])

    def test_a_supervisor_that_holds_the_lock_needs_nothing(self) -> None:
        scheduler = self.scheduler
        _, engine = self._old_supervisor()
        holder = subprocess.Popen([sys.executable, "-c", HOLDER, str(MARKETPLACE), str(self.home)],
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.processes.append(holder)
        self.assertEqual("held", holder.stdout.readline().strip())
        self.assertFalse(scheduler.needs_update(self.ctx))
        with mock.patch.object(scheduler, "stop") as stop:
            scheduler.start(self.ctx)
        stop.assert_not_called()
        holder.stdin.close()



def _alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def _kill(pid: int) -> None:
    try:
        os.kill(pid, signal.SIGKILL)
    except OSError:
        pass


if __name__ == "__main__":
    unittest.main()
