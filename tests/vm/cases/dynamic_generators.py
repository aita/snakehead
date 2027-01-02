# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A for over an Any is lazy: a generator gives one value per step, so an endless one can be
# left with break, and a list being appended to is read up to its current end each step.
def naturals():
    n = 0
    while True:
        print("make", n)
        yield n
        n = n + 1

def squares(src):
    for v in src:
        yield v * v

def main():
    for x in naturals():
        print("got", x)
        if x == 2:
            break
    g = squares(naturals())
    for y in g:
        print("sq", y)
        if y > 5:
            break
    print("rest", next(g))
    xs = [1, 2]
    for x in xs:
        if x < 4:
            xs.append(x + 2)
        print("x", x)
    for c in "ab":
        print(c)
    for k in {"p": 1, "q": 2}:
        print(k)
    for f in [0.5, True, None]:
        print(f)
    else:
        print("else ran")

if __name__ == "__main__":
    main()
