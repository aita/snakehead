"""A child whose status something else has taken (tests/io_test.py starts the program with SIGCHLD ignored, so
that the system does): its returncode is 0, as nobody can know it."""

import subprocess
import time

p = subprocess.Popen(["sh", "-c", "exit 3"])
time.sleep(0.2)
print(p.poll(), p.wait(), p.returncode)
print(subprocess.run(["sh", "-c", "echo out; exit 4"], capture_output=True))
p = subprocess.Popen(["sleep", "10"])
p.kill()
print(p.wait())
