"""TimeoutExpired shows the seconds as they were given."""

import subprocess

for t in [0.01, 0.0]:
    try:
        subprocess.run(["sleep", "5"], timeout=t)
    except subprocess.TimeoutExpired as e:
        print(str(e)[:36], e.timeout > -1)
try:
    subprocess.run(["sleep", "3"], timeout=1)
except subprocess.TimeoutExpired as e:
    print(e)
print(subprocess.TimeoutExpired("a", 2.0), subprocess.TimeoutExpired("a", 2), subprocess.TimeoutExpired("a", 2.5))
