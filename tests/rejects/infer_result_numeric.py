# error: 5:12: cannot infer one type for the result of f: float here, int before: int and float do not join
def f(n):
    if n > 0:
        return 0
    return 0.5


def main():
    print(f(1))


if __name__ == "__main__":
    main()
