"""The program's first module (python -m launch): the package's __init__.py has run before
its first line, though nothing here imports the package until main() does."""
print("launch.__main__: starts")


def main() -> None:
    from launch.parts import describe
    import launch
    print(describe(2), launch.STEPS)


if __name__ == "__main__":
    main()
