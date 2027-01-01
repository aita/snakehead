# snakehead: mode=python
"""CPython's errors for a value of the wrong type in code without hints: `in` on a str or a bytes, an attribute stored on
a number or None, an index past 64 bits."""


def g(o, n): return getattr(o, n)
class A: pass
a = A(); a.x = None; a.y = 5; a.z = "b"; a.q = b"a"
def tried(k):
    try:
        if k == 0: print(g(a, "x") in "abc")
        elif k == 1: print(g(a, "y") in "abc")
        elif k == 2: print(g(a, "z") in "abc")
        elif k == 3: print(g(a, "x") not in "abc")
        elif k == 4: print(g(a, "x") in b"abc")
        elif k == 5: print(g(a, "y") in b"abc")
        elif k == 6: print(g(a, "z") in b"abc")
        elif k == 7: print(g(a, "q") in b"abc")
        elif k == 8: print(g(a, "x") in str(k))
        elif k == 10: print("x".join(g(a, "x")))
        elif k == 11: print("xyz".find(g(a, "x")))
        elif k == 12: print("xyz".startswith(g(a, "x")))
        elif k == 13: print("xyz" < g(a, "x"))
        elif k == 15: print("xyz"[g(a, "x")])
        elif k == 16: print("x" * g(a, "x"))
        elif k == 17: print("x,y".split(g(a, "y")))
        elif k == 18: a.y.w = 1
        elif k == 19: "s".w = 2
    except Exception as e:
        print(k, type(e).__name__, e)
for i in range(20):
    tried(i)


def index(k):
    big = 1 << 70
    xs = [1, 2, 3]
    for i in [big, -big]:
        try:
            if k == 0:
                xs[i] += 1
            elif k == 1:
                xs[i] = 2
            elif k == 2:
                print("abc"[i] == 'a')
            elif k == 3:
                print((1,2,3)[i])
            elif k == 4:
                t = (1, 2, 3)
                print(t[i])
        except (IndexError, OverflowError) as e:
            print(k, type(e).__name__, e)
for k in range(5):
    print(k)
    index(k)
