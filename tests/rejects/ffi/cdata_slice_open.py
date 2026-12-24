# error: 5:7: slice stop must be specified, of a cdata 'int[3]'
from _mod import ffi

p = ffi.new("int[3]")
print(p[1:])
