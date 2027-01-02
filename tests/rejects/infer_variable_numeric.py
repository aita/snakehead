# error: 4:5: a float where an int is expected: int and float do not join
def main():
    x = len("")
    x = x + 1.5
    print(x)


if __name__ == "__main__":
    main()
