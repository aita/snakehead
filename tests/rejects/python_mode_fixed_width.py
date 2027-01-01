# error: 6:10: i32 is a hint that changes what is computed, and in python mode a hint is a comment: write int or float here, or the module in mode=snakehead
# SPDX-License-Identifier: MIT
# snakehead: mode=python
from snakehead import i32

def f(x: i32):
    return x

print(f(3))
