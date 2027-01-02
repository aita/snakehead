# snakehead: mode=python
"""Several calls that return None, as values in one statement."""


class Base:
    def note(self):
        print("base")


class Sub(Base):
    def note(self):
        print([super().note(), super().note()])


def main():
    ys = [3, 1, 2]
    print(ys.insert(-1, 8), ys, ys.reverse(), ys, ys.sort())
    print([Sub().note(), Sub().note()])


if __name__ == "__main__":
    main()
