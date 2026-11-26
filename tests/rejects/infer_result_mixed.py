# error: 5:12: cannot infer one type for the result of f: str here, int before
def f(n):
    if n > 0:
        return 1
    return "none"


def main():
    print(f(1))


if __name__ == "__main__":
    main()
