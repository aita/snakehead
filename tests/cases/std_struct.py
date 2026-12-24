# struct: calcsize() of every code and byte order, and its errors, against CPython.
import struct

for prefix in ["", "@", "=", "<", ">", "!"]:
    codes = "xcbB?hHiIlLqQefdsp"
    if prefix == "" or prefix == "@":
        codes += "nNP"
    print(repr(prefix), [struct.calcsize(prefix + c) for c in codes])
    print([struct.calcsize(prefix + "c" + c) for c in codes])
    print([struct.calcsize(prefix + "B3" + c + "0" + c) for c in codes])

for f in ["", "<", "3h2x5s", "!hxx 3s", "c0i", "ic", "@ci", "<0s", "12p", " h", "h ", "<10000000d"]:
    print(repr(f), struct.calcsize(f))

for f in ["z", "3", "<n", "2 h", "<<h", "z<", "99999999999999999999B", "9223372036854775807i", "h<"]:
    try:
        print(struct.calcsize(f))
    except struct.error as e:
        print(e)

s = struct.Struct("<IHH")
print(s.size, s.format)
