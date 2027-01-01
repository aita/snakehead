# error: 8:1: with modules in [exports] of snakehead.toml a host runs the module's top, and this main guard with it: make it one call of a function, at the end of the module
def main() -> None:
    print("main")


# (its two statements are the top's, not the entry point's)

if __name__ == "__main__":
    print("once")
    main()
