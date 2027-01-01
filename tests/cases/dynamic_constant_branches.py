# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A constant that a call passes and a branch of the function is not for: `if callable(key): return key(o)` with "x".
class P:
    def __init__(self): self.v = 7
def get(o, key):
    if callable(key): return key(o)
    return getattr(o, key)
print(get(P(), "v"), get(P(), lambda p: p.v + 1))
def text(fmt):
    if isinstance(fmt, bytes): fmt = fmt.decode()
    return fmt + "!"
print(text("a"))
def text2(fmt):
    try: fmt = fmt.decode()
    except AttributeError: pass
    return fmt
print(text2("a"))
def items(fmt):
    if isinstance(fmt, dict): return list(fmt.items())
    return fmt
print(items("a"))
def order(fmt):
    if isinstance(fmt, str): return fmt[0] in "<>"
    return fmt[0] in b"<>"
print(order("<h"))
import struct

def read(data, fmt):
    if isinstance(fmt, bytes): fmt = fmt.decode()
    return struct.unpack(fmt, data)
print(read(b"\1\0\2\0", "<hh"), read(b"\1\0", b"<h"))
def bad(data, fmt):
    return struct.unpack(fmt, data)
try: bad(b"\1", "<q")
except struct.error as e: print(e)
def size(fmt):
    if fmt[0] in "<>": return struct.calcsize(fmt)
    return struct.calcsize("<" + fmt)
print(size("<hh"), size("q"), read(b"\1", "b"))
def pick(o, name):
    if name is None: return o
    if name.startswith("_"): return "private"
    return getattr(o, name)
class C:
    x = 1
    _y = 2
print(pick(C(), "x"), pick(C(), "_y"), pick(3, None))
def conv(v, how):
    if how == "int": return int(v)
    if how: return how(v)
    return v
def rd(d, f, how=None):
    a, = struct.unpack(f, d)
    return conv(a, how)
print(rd(b"\1", "b", "int"), rd(b"\1", "b", str), rd(b"\1", "b"))
