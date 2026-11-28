"""Start the local DEPLOY command inside Microsoft's stock WinPE shell."""
import os
from pathlib import Path
import socket
import subprocess
import time

work = Path(os.environ["GUEST_WORK"])
os.chdir(work)
keys = {
    " ": "spc", ":": "shift-semicolon", "\\": "backslash",
    "%": "shift-5", "(": "shift-9", ")": "shift-0", ".": "dot",
    "-": "minus",
}

def marker():
    result = subprocess.run(["mtype", "-i", "report.img", "::/QA.LOG"],
                            capture_output=True, check=False)
    return b"QA_SETUP_STARTED" in result.stdout

def key(monitor, names):
    monitor.sendall(f"sendkey {names} 40\n".encode("ascii"))
    time.sleep(0.10)

time.sleep(70)
for attempt in range(3):
    if marker():
        break
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as monitor:
        monitor.connect("monitor.sock")
        key(monitor, "shift-f10")
        time.sleep(3)
        # Each WinPE boot assigns fresh drive letters to the optical media.
        command = r"for %d in (c d e f g h i j k) do if exist %d:\deploy-qa.cmd call %d:\deploy-qa.cmd"
        for char in command:
            key(monitor, keys.get(char, char))
        key(monitor, "ret")
    time.sleep(25)
