# error: 5:5: a call with these arguments does not make the type written: another Popen
# SPDX-License-Identifier: MIT
from subprocess import PIPE, Popen

p = Popen[str](["true"], stdout=PIPE)
print(p.wait())
