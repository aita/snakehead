# snakehead: mode=python


class K:
    def __init__(self, n):
        self.n = n

    def __repr__(self):
        if self.n == 1:
            ds["b"] = K(5)
            di[7] = K(6)
        if self.n == 2:
            ds.pop("a", None)
            di.clear()
            di[9] = K(8)
        return f"K{self.n}"


ds = {"a": K(1)}
di = {1: K(1), 2: K(2), 3: K(3)}
print(ds)
print(di)
print(f"{ds} {di!r}")
ds = {"a": K(2), "c": K(4)}
print(str(ds), [ds])
