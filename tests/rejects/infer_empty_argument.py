# error: 7:13: an empty container passed to f: its type comes from another call of f with a value
def f(xs):
    return len(xs)


def main():
    print(f([]))


if __name__ == "__main__":
    main()
