# SPDX-License-Identifier: MIT
# snakehead: mode=python
# contextlib.ExitStack
from contextlib import ExitStack, closing, suppress
class CM:
    def __init__(self, n, sup=False): self.n = n; self.sup = sup
    def __enter__(self): print("in", self.n); return self.n
    def __exit__(self, *a): print("out", self.n, a[0], a[1]); return self.sup
with ExitStack() as st:
    print(st.enter_context(CM(1)), st.enter_context(CM(2)))
    @st.callback
    def bye(): print("bye")
    st.callback(print, "x", 1, sep="-")
    st.push(CM(3))
    st.push(lambda *e: print("cb", e))
with ExitStack() as st:
    st.push(CM(4)); st.push(CM(5, True)); st.push(CM(6))
    raise ValueError("v")
def boom(*a): raise KeyError("k")
try:
    with ExitStack() as st:
        st.push(CM(7)); st.push(boom)
        raise ValueError("v")
except KeyError as e: print(repr(e), repr(e.__context__))
try:
    with ExitStack() as st: st.push(boom); st.push(lambda t, v, tb: 1 / 0)
except KeyError as e: print(repr(e), repr(e.__context__), e.__context__.__context__)
s = ExitStack(); s.push(CM(8)); t = s.pop_all(); s.close(); t.close()
try: ExitStack().enter_context(5)
except TypeError as e: print(e)
with ExitStack() as st: f = st.enter_context(open(__file__)); print(f.closed)
print(f.closed)
class Sub(ExitStack):
    def extra(self): return "sub"
with Sub() as u: print(u.extra()); u.callback(lambda: print("s"))
