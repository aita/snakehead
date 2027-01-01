# snakehead: mode=python
# An object's default text in a module with variables named id, type and hex.
class C: pass
c = C()
for id in range(2): print(id)
type = "t"; hex = 3
print(str(c).startswith("<__main__.C object at 0x"), type, hex)
print(c is c)
s = f"{c}"; print(len(s) > 20, repr(c) == s)
