# error: 5:9: Popen can only be called here
# SPDX-License-Identifier: MIT
from subprocess import Popen

start = Popen
print(start(["true"]).wait())
