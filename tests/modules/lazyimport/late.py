"""Read only by functions that import it themselves (lazyimport.py)."""
print("late runs")
xs = [1, 2]


def get() -> int:
    return len(xs)


class Counter:
    start: int = len(xs)

    def go(self) -> int:
        return self.start + helper()


def helper() -> int:
    xs.append(1)
    return get()
