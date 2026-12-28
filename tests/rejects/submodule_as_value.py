# error: 4:5: module os.path is used as a value: only os.path.name is supported
import os

p = os.path
print(p)
