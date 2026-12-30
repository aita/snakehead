# error: 6:5: passes deep an ever larger type


def deep(x, scale):
    deep(x, 1.5)
    deep([x], 1)


deep(1, 1)
