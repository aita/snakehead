# SPDX-License-Identifier: MIT
# snakehead: mode=python
# Special methods called by their names; an exception's context that may be None
class C:
    def __enter__(self): return 1
    def __exit__(self, *a): print("x"); return True
    def __len__(self): return 3
    def __repr__(self): return "r"
    def close(self): return self.__exit__(None, None, None)
c = C()
print(c.__enter__(), c.__exit__(1, 2, 3), c.__len__(), c.__repr__(), c.close(), C.__len__(c), c.__str__(), c.__hash__() == hash(c))
try: 1 / 0
except ZeroDivisionError as e:
    try: print(e.__context__.args)
    except AttributeError as x: print(x)
    print(e.__context__, e.__cause__)
class D(C):
    def __exit__(self, *a): super().__exit__(*a); return "D"
    def __len__(self): return super().__len__() + 1
print(D().__exit__(None, None, None), D().__len__(), D().close())
