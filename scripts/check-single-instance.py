"""Verify simultaneous startup and crash recovery without opening any GUI."""
import pathlib
import select
import signal
import subprocess
import sys
import tempfile


def result(process):
    if not select.select([process.stdout], [], [], 5)[0]:
        raise AssertionError("instance-lock child did not respond")
    return process.stdout.readline().strip()


children = []
try:
    with tempfile.TemporaryDirectory(prefix="work-sticky-lock-") as folder:
        lock = pathlib.Path(folder) / "gui.lock"
        arguments = [sys.argv[1], "--instance-lock-holder", str(lock)]
        for _ in range(8):
            children.append(subprocess.Popen(arguments, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True))
        outcomes = [result(process) for process in children]
        assert outcomes.count("OWNED") == 1, outcomes
        assert outcomes.count("BUSY") == 7, outcomes
        owner = children[outcomes.index("OWNED")]
        for process, outcome in zip(children, outcomes):
            if outcome == "BUSY":
                assert process.wait(timeout=5) == 0
        assert owner.poll() is None, "owner must retain the lock until termination"
        owner.send_signal(signal.SIGKILL)
        assert owner.wait(timeout=5) == -signal.SIGKILL
        assert lock.exists(), "the persistent lock file must not be removed"
        assert lock.stat().st_mode & 0o777 == 0o600
        restarted = subprocess.Popen(arguments, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        children.append(restarted)
        assert result(restarted) == "OWNED", "crashed owner prevented restart"
        restarted.terminate()
        restarted.wait(timeout=5)
        replacement = subprocess.Popen(arguments, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        children.append(replacement)
        assert result(replacement) == "OWNED", "normal exit prevented restart"
        replacement.terminate()
        replacement.wait(timeout=5)
        print("单实例进程验收通过：8进程竞争仅1项持锁，异常与正常退出均可重启")
finally:
    for process in children:
        if process.poll() is None:
            process.kill()
            process.wait(timeout=5)
