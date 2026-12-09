# error: 4:11: printing a list[<unknown>] is not supported yet: the type of the elements of xs could not be determined; add a type annotation
def show(n):
    xs = []
    print(xs)
    return n


def main():
    print(show(1))


if __name__ == "__main__":
    main()
