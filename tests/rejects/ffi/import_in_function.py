# error: 3:5: inside a function: import a generated module at the top
def main() -> None:
    from _mod import lib
    print(lib.add(1, 2))


if __name__ == "__main__":
    main()
