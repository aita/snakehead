# error: 7:11: cannot infer the result of f: every return waits on a recursive call
def f(n):
    return f(n - 1)


def main():
    print(f(1))


if __name__ == "__main__":
    main()
