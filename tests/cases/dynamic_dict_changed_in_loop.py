# snakehead: mode=python
# A dict of dynamic code that changes size while a loop walks it is a RuntimeError.
class K:
    def __init__(self, x: int) -> None:
        self.x = x

    def __hash__(self) -> int:
        return self.x

    def __eq__(self, other: object) -> bool:
        return isinstance(other, K) and self.x == other.x

    def __repr__(self) -> str:
        return f"K{self.x}"


def main() -> None:
    for act in range(4):
        for how in range(8):
            d = {(1, "a"): 1, (2, "b"): 2, (3, "c"): 3}
            seen = 0

            def change() -> None:
                if act == 0:
                    d[(9, "z")] = 0
                elif act == 1:
                    d.pop((2, "b"), 0)
                elif act == 2:
                    d.pop((1, "a"), 0)
                    d[(seen + 10, "y")] = 5
                else:
                    d[(1, "a")] += 1

            try:
                if how == 0:
                    for k in d:
                        seen += 1
                        change()
                elif how == 1:
                    for k in d.keys():
                        seen += 1
                        change()
                elif how == 2:
                    for v in d.values():
                        seen += v
                        change()
                elif how == 3:
                    for k, v in d.items():
                        seen += v
                        change()
                elif how == 4:
                    for i, k in enumerate(d):
                        seen += i
                        change()
                elif how == 5:
                    print([bool(d.pop(k, 0)) for k in d])
                elif how == 6:
                    for k in d:
                        seen += 1
                        change()
                        break
                else:
                    for k in d:
                        for v in d.values():
                            seen += v
                        change()
                print(act, how, seen, d)
            except RuntimeError as e:
                print(act, how, seen, e, d)
    o = {K(1): 1, K(2): 2}
    try:
        for q in o:
            o[K(q.x + 10)] = 1
    except RuntimeError as e:
        print(e, o)
    f = {1.5: 1}
    try:
        for g in f.keys():
            f.clear()
    except RuntimeError as e:
        print(e, f)


main()
