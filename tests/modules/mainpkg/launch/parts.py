"""A submodule __main__.py imports: loaded after the package's __init__.py."""
print("launch.parts: loaded")


def describe(n: int) -> str:
    return "part " + str(n)
