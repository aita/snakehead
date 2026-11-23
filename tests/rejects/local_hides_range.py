# error: 3:14: local variable range is used before it is assigned
def main() -> None:
    for i in range(2):
        print(i)
    range = 3
    print(range)


if __name__ == "__main__":
    main()
