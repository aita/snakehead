# error: 9:7: module variable X is read here before the top's own assignment of it; a function that assigns it through `global` may have run first
# CPython prints 5 here (setx assigned X); the check does not follow the call, and says so
def setx() -> None:
    global X
    X = 5


setx()
print(X)
X = 1


def main() -> None:
    print(X)


if __name__ == "__main__":
    main()
