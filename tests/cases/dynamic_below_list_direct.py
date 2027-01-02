# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What is done with an object of a class below list, by the list that it holds, and where a class has another method for it.


class Quiet(list):
    def total(self):
        t = 0
        for x in self:
            t += x.n
        return t + len(self)


class Node:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        return "N%d" % self.n


class Sub(Node):
    def only(self):
        return self.n * 100


class Sub2(Node):
    def only(self):
        return self.n * 1000


class Items(list):
    pass


class Loud(Items):
    def append(self, x):
        print("loud", x)
        super().append(x)

    def __len__(self):
        return 99

    def pop(self, i=-1):
        return "popped"

    def __getitem__(self, i):
        return "item"


def use(xs):
    xs.append(Node(1))
    print(len(xs))
    for x in xs:
        print(x)
    print(xs[0], xs.pop())


def errors():
    q = Quiet()
    for f in (lambda: q.pop(), lambda: q.pop(0), lambda: q[0], lambda: q[-1]):
        try:
            f()
        except IndexError as e:
            print(e)
    q.append(Node(1))
    for f in (lambda: q.pop(5), lambda: q[3]):
        try:
            f()
        except IndexError as e:
            print(e)
    try:
        q["a"]
    except TypeError as e:
        print(e)


def growing():
    q = Quiet()
    q.append(Node(3))
    for x in q:
        if x.n:
            q.append(Node(x.n - 1))
    print(q, x, q.total())
    while len(q):
        d = q.pop(0)
        print(d.n, end=" ")
    print()
    for y in q:
        pass
    try:
        print(y)
    except UnboundLocalError as e:
        print(e)


def only(n):
    q = Quiet()
    r = Quiet()
    for i in range(n):
        q.append(Sub(i) if i % 2 else Sub2(i))
        r.append("s")
    for x in q:
        print(x.only(), end=" ")
    for s in r:
        print(s, end=" ")
    print()


def none(n):
    q = Quiet()
    q.append(None)
    q.append(Sub(n))
    q.append(Sub2(n))
    for x in q:
        if x is None:
            print("none")
        else:
            print(x.only())
    for x in q:
        try:
            print(x.only())
        except AttributeError as e:
            print(e)


def reuse(q):
    for x in q:
        print(x.n)
    x = "text"
    print(x)
    for k in range(2):
        for x in q:
            print(x)
    print(x)


def named(q, name):
    setattr(q, name, lambda x: print("mine", x))
    q.append(3)
    print(q)


class Own(list):
    def __init__(self, n):
        self.append = lambda x: print("own", x)
        self.n = n


class Later(list):
    pass


Later.append = lambda self, x: print("class", x)


def others():
    named(Items(), "app" + "end")
    m = Own(3)
    m.append(4)
    print(m, len(m))
    n = Later()
    n.append(4)
    print(n)


if __name__ == "__main__":
    use(Items())
    use(Loud())
    errors()
    growing()
    only(4)
    none(5)
    z = Quiet()
    z.append(Sub(4))
    reuse(z)
    others()
