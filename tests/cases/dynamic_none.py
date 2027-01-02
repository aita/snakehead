"""Operations on values that are a T or None in dynamic code: those of T, and CPython's error where one is None."""

# snakehead: mode=python


def noisy(v):
    print("noisy", v, end="; ")
    return v


def said(text):
    print("said", text, end="; ")
    return text


class Vec:
    def __init__(self, x):
        self.x = x

    def __add__(self, other):
        return Vec(self.x + (0 if other is None else other.x))

    def __radd__(self, other):
        return Vec(self.x + 100)

    def __lt__(self, other):
        return other is None or self.x < other.x

    def __eq__(self, other):
        return other is not None and self.x == other.x


class Item:
    def __init__(self, w):
        self.w = w
        self.owner = None

    def heavy(self, than):
        return self.w > than


class Box:
    def __init__(self):
        self.xs = None
        self.d = None
        self.n = None
        self.m = None
        self.s = None
        self.pt = None
        self.f = None
        self.item = None
        self.call = None
        self.vec = None
        self.b = None

    def fill(self):
        self.xs = [1, 2, 3]
        self.d = {"a": 1}
        self.n = 7
        self.m = 2
        self.s = "abc"
        self.pt = (1, 2)
        self.f = 1.5
        self.item = Item(4)
        self.call = lambda n: n + 1
        self.vec = Vec(5)
        self.b = b"xy"

    def e0(self):
        print(self.item.w)

    def e1(self):
        print(self.item.heavy(noisy(3)))

    def e2(self):
        print(self.item.owner.w)

    def e3(self):
        print(self.item.w + noisy(1))

    def e4(self):
        print(self.xs[0])

    def e5(self):
        print(self.xs[noisy(1)])

    def e6(self):
        print(self.xs[self.m])

    def e7(self):
        print(self.xs[noisy(0) : 2])

    def e8(self):
        print(self.xs[1:])

    def e9(self):
        print(self.xs[self.item.w - 3])

    def e10(self):
        print(self.d["a"])

    def e11(self):
        print(self.d.get("b", 3))

    def e12(self):
        print(self.n + 1)

    def e13(self):
        print(1 + self.n)

    def e14(self):
        print(self.n + self.m)

    def e15(self):
        print(self.n + noisy(1))

    def e16(self):
        print(noisy(1) - self.n)

    def e17(self):
        print(self.n * noisy(2) // self.m)

    def e18(self):
        print(-self.n)

    def e19(self):
        print(~self.n)

    def e20(self):
        print(self.n / 2, self.n // 2, self.n % 3)

    def e21(self):
        print(self.n & 3 | self.m ^ 1)

    def e22(self):
        print(self.n << 1 >> 1)

    def e23(self):
        print(self.f * self.n - self.f)

    def e24(self):
        print(self.s + "d")

    def e25(self):
        print("d" + self.s)

    def e26(self):
        print(self.s * 2, 2 * self.s)

    def e27(self):
        print("ab" * self.m)

    def e28(self):
        print("%s %s" % (self.s, self.n))

    def e29(self):
        print("%s" % self.n)

    def e30(self):
        print(self.b + b"z")

    def e31(self):
        print(b"z" + self.b)

    def e32(self):
        print(self.xs + [4])

    def e33(self):
        print([0] + self.xs)

    def e34(self):
        print(self.xs * self.m)

    def e35(self):
        print(self.pt + (3,))

    def e36(self):
        print(self.n < 3)

    def e37(self):
        print(3 <= self.n)

    def e38(self):
        print(self.n > self.m)

    def e39(self):
        print(self.n >= noisy(2))

    def e40(self):
        print(self.s < "b")

    def e41(self):
        print("b" > self.s)

    def e42(self):
        print(self.f < self.n)

    def e43(self):
        print(self.n == 7, self.n != self.m, self.n is None)

    def e44(self):
        print(1 < self.n < 100)

    def e45(self):
        print(2 in self.xs)

    def e46(self):
        print("a" in self.d, "z" not in self.s)

    def e47(self):
        print(len(self.xs), len(self.s))

    def e48(self):
        print(sum(self.xs), max(self.xs), sorted(self.xs))

    def e49(self):
        print(abs(self.n), int(self.n), float(self.n))

    def e50(self):
        print(str(self.n), f"{self.n}", repr(self.s))

    def e51(self):
        print([x + 1 for x in self.xs])

    def e52(self):
        print(self.call(2))

    def e53(self):
        print(self.call(noisy(3)))

    def e54(self):
        print((self.vec + Vec(1)).x)

    def e55(self):
        print((Vec(1) + self.vec).x)

    def e56(self):
        print(self.vec < Vec(9), Vec(9) == self.vec)

    def e57(self):
        print(self.s.upper()[0])

    def e58(self):
        print(self.n if self.n and self.n > 3 else 0)

    def e59(self):
        print((self.n or 5) + 1)

    def e60(self):
        print(self.item and self.item.w)

    def s0(self):
        self.n += 1
        print(0)

    def s1(self):
        self.n -= noisy(1)
        print(0)

    def s2(self):
        self.f += self.n
        print(0)

    def s3(self):
        self.s += "d"
        print(0)

    def s4(self):
        self.b += b"z"
        print(0)

    def s5(self):
        self.xs += [noisy(4)]
        print(0)

    def s6(self):
        self.xs[0] += 5
        print(0)

    def s7(self):
        self.xs[noisy(1)] *= noisy(2)
        print(0)

    def s8(self):
        self.xs[1] = 9
        print(0)

    def s9(self):
        self.xs[noisy(1)] = noisy(8)
        print(0)

    def s10(self):
        self.xs[0:1] = [5, 6]
        print(0)

    def s11(self):
        self.d["b"] = 2
        print(0)

    def s12(self):
        self.d[said("c")] = noisy(3)
        print(0)

    def s13(self):
        self.d["a"] += noisy(1)
        print(0)

    def s14(self):
        del self.xs[0]
        print(0)

    def s15(self):
        del self.xs[noisy(0)]
        print(0)

    def s16(self):
        del self.xs[: noisy(1)]
        print(0)

    def s17(self):
        del self.d["a"]
        print(0)

    def s18(self):
        self.xs.append(noisy(3))
        print(0)

    def s19(self):
        self.item.w = noisy(5)
        print(0)

    def s20(self):
        self.item.w += noisy(6)
        print(0)

    def s21(self):
        self.item.owner = self.item
        print(0)

    def s22(self):
        self.item.owner.w -= 1
        print(0)

    def s23(self):
        self.n = self.n
        print(0)

    def loop(self):
        t = 0
        for x in self.xs:
            t += x
        print(t)

    def show(self):
        print(
            self.xs,
            self.d,
            self.n,
            self.m,
            self.s,
            self.pt,
            self.f,
            self.b,
            self.item and self.item.w,
        )


def tried(name, f):
    try:
        print(name, end=" ")
        f()
    except (TypeError, AttributeError) as e:
        print(type(e).__name__, e)


def run(box):
    tried("e0", lambda: box.e0())
    tried("e1", lambda: box.e1())
    tried("e2", lambda: box.e2())
    tried("e3", lambda: box.e3())
    tried("e4", lambda: box.e4())
    tried("e5", lambda: box.e5())
    tried("e6", lambda: box.e6())
    tried("e7", lambda: box.e7())
    tried("e8", lambda: box.e8())
    tried("e9", lambda: box.e9())
    tried("e10", lambda: box.e10())
    tried("e11", lambda: box.e11())
    tried("e12", lambda: box.e12())
    tried("e13", lambda: box.e13())
    tried("e14", lambda: box.e14())
    tried("e15", lambda: box.e15())
    tried("e16", lambda: box.e16())
    tried("e17", lambda: box.e17())
    tried("e18", lambda: box.e18())
    tried("e19", lambda: box.e19())
    tried("e20", lambda: box.e20())
    tried("e21", lambda: box.e21())
    tried("e22", lambda: box.e22())
    tried("e23", lambda: box.e23())
    tried("e24", lambda: box.e24())
    tried("e25", lambda: box.e25())
    tried("e26", lambda: box.e26())
    tried("e27", lambda: box.e27())
    tried("e28", lambda: box.e28())
    tried("e29", lambda: box.e29())
    tried("e30", lambda: box.e30())
    tried("e31", lambda: box.e31())
    tried("e32", lambda: box.e32())
    tried("e33", lambda: box.e33())
    tried("e34", lambda: box.e34())
    tried("e35", lambda: box.e35())
    tried("e36", lambda: box.e36())
    tried("e37", lambda: box.e37())
    tried("e38", lambda: box.e38())
    tried("e39", lambda: box.e39())
    tried("e40", lambda: box.e40())
    tried("e41", lambda: box.e41())
    tried("e42", lambda: box.e42())
    tried("e43", lambda: box.e43())
    tried("e44", lambda: box.e44())
    tried("e45", lambda: box.e45())
    tried("e46", lambda: box.e46())
    tried("e47", lambda: box.e47())
    tried("e48", lambda: box.e48())
    tried("e49", lambda: box.e49())
    tried("e50", lambda: box.e50())
    tried("e51", lambda: box.e51())
    tried("e52", lambda: box.e52())
    tried("e53", lambda: box.e53())
    tried("e54", lambda: box.e54())
    tried("e55", lambda: box.e55())
    tried("e56", lambda: box.e56())
    tried("e57", lambda: box.e57())
    tried("e58", lambda: box.e58())
    tried("e59", lambda: box.e59())
    tried("e60", lambda: box.e60())
    tried("s0", lambda: box.s0())
    tried("s1", lambda: box.s1())
    tried("s2", lambda: box.s2())
    tried("s3", lambda: box.s3())
    tried("s4", lambda: box.s4())
    tried("s5", lambda: box.s5())
    tried("s6", lambda: box.s6())
    tried("s7", lambda: box.s7())
    tried("s8", lambda: box.s8())
    tried("s9", lambda: box.s9())
    tried("s10", lambda: box.s10())
    tried("s11", lambda: box.s11())
    tried("s12", lambda: box.s12())
    tried("s13", lambda: box.s13())
    tried("s14", lambda: box.s14())
    tried("s15", lambda: box.s15())
    tried("s16", lambda: box.s16())
    tried("s17", lambda: box.s17())
    tried("s18", lambda: box.s18())
    tried("s19", lambda: box.s19())
    tried("s20", lambda: box.s20())
    tried("s21", lambda: box.s21())
    tried("s22", lambda: box.s22())
    tried("s23", lambda: box.s23())
    tried("loop", lambda: box.loop())
    box.show()


full = Box()
full.fill()
run(full)
run(Box())
