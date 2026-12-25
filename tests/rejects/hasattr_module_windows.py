# error: 5:7: hasattr() of module os: startfile is there on Windows alone
# SPDX-License-Identifier: MIT
import os

print(hasattr(os, "startfile"))
