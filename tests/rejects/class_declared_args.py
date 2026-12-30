# error: 3:5: E declares the field args, which the exception has already: not supported yet (leave the declaration out, or rename it)
class E(Exception):
    args: tuple[str, ...]


print(E("a").args)
