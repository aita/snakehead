# error: 7:12: no overload of run takes
# SPDX-License-Identifier: MIT
import subprocess
import sys

text = len(sys.argv) > 1
print(type(subprocess.run(["true"], text=text)))
