# error: 2:1: cannot infer one signature for wrap: it is called with
def wrap(x):
    return (x, 1)


def main():
    print(wrap(1), wrap("a"))


if __name__ == "__main__":
    main()
