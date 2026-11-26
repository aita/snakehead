# error: 6:20: cannot infer one type for parameter k of Shape.area
class Shape:
    def __init__(self):
        self.n = 1

    def area(self, k):
        return k


class Square(Shape):
    def area(self, k):
        return k


def main():
    s = Square()
    print(s.area(2), s.area("x"))


if __name__ == "__main__":
    main()
