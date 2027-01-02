# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A list written in the operation that gives it to typed code is nobody else's: dynamic code changes what typed code
# made of it. One that the code called may hold is as any other: its changes are refused (dynkept.py).
import keeper


def dyn(c, xs, kept):
    kept.append(xs)
    return c(xs)


def bad(xs, kept):
    kept.append(xs)
    raise ValueError("no")


def check(name, kept, get, f):
    try:
        f()
    except TypeError:
        pass
    print(name, kept.pop() == get())


def main():
    for h in [keeper.Both(), 1]:
        if isinstance(h, int):
            continue
        for c in [keeper.Rows, 1][:1]:
            n = 3
            h.xs = [n, 4]
            h.xs.append(1)
            h.rows = [[n], [4, 5]]
            h.rows[0].append(6)
            h.rows.append([n])
            h.rows[-1].append(7)
            h.rows[0] = [i for i in range(n)]
            h.rows[0].append(8)
            h.rows += [[1], []]
            h.rows[-1].append(9)
            h.rows.extend([[2], []])
            h.rows[-1].append(9)
            h.rows.insert(0, [])
            h.rows[0].append(5)
            h.rows[0:1] = [[n], [7]]
            h.rows[1].append(8)
            print(h.xs, h.rows)
            r = c([[1], [n]])
            r.rows.append([5])
            r.rows[0].append(5)
            print(r.rows, c(rows=[]).rows)
            h.rows = [[0] * n for _ in range(n)]
            h.rows[1][0] = 5
            h.rows[1].append(6)
            h.rows = [[n * j for j in range(n)] for _ in range(2)]
            h.rows[1][0] = 5
            r = c([[n] for _ in range(2)])
            r.rows[1].append(n)
            zs = [[7], "x"][0]
            h.rows += [zs]
            print(h.rows, r.rows)
            r = c([])
            r.rows.append([5])
            print(r.rows)
            print(c(sorted([[2], [1]])).rows)
            # not one's own: the callee keeps it
            fs = [dyn, 1][0]
            kept = []
            q = fs(c, [[1]], kept)
            check("through", kept, lambda: q.rows, lambda: q.rows.append([1]))
            q = fs(c, [[1]], kept)
            check("through item", kept, lambda: q.rows, lambda: q.rows[0].append(1))
            g = [bad, 1][0]
            try:
                g([[1]], kept)
            except ValueError:
                pass
            h.rows = kept[0]
            check("raised", kept, lambda: h.rows, lambda: h.rows.append([1]))
            ys = [[1, 2], "x"][0]
            h.rows = [ys, [3]]
            h.rows[1].append(4)
            try:
                h.rows[0].append(5)
            except TypeError:
                pass
            print(ys == h.rows[0], h.rows[1])


main()
