import across as api
print(type(1).__name__, type(type(1)).__name__, type(int).__name__, 1, type(type(type(1))).__name__)
class C: pass
print(type(C).__name__, type(C()).__name__, type(api.P).__name__, type(C) is type(int), type(int) is type(str), type(int))
def f(): pass
print(type(f).__name__, type(None).__name__, type([]).__name__, type(api.keep).__name__, type(api).__name__, type(x for x in []).__name__)
print(repr(type(int)))
api.keep(type(C))
print(api.show(type(int)), api.show(int), api.show(type(1)))
