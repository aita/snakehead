# differs: typed dynamic
# TimeoutExpired.timeout is a float, without a warning
import subprocess, sys
try:
    subprocess.run(["sleep", "3"], timeout=1)
except subprocess.TimeoutExpired as e:
    print(e, e.timeout)
