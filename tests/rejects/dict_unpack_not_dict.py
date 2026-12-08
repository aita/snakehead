# error: 3:14: unpacking ** in a dict display takes a dict
def main() -> None:
    print({**3})


if __name__ == "__main__":
    main()
