# snakehead: mode=python


def describe(value):
    return f"{type(value).__name__}: {value}"


setting = 80
print(describe(setting))
setting = "eighty"
print(describe(setting))
