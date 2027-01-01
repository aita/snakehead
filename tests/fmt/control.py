"""Control flow: if/elif/else, loops with else, try, with, return and raise forms."""


def control(values: list[int]) -> tuple[int, int]:
    global counter
    if not values: return 0, 0
    elif len(values) == 1:
        pass
    else:

        values = values[:]
    for index, value in enumerate(values):
        if value < 0:
            continue
    else:
        pass
    while values:
        values.pop()
        if not values:
            break
    else:
        pass
    try:
        result = compute(values)
    except (ValueError, TypeError) as error:
        raise RuntimeError("failed") from error
    except KeyError:
        raise
    else:
        pass
    finally:
        cleanup()
    with open("file") as handle, open("other") as other:
        handle.read()
    with lock:
        pass
    for (a, b) in pairs:
        pass
    for x in 1, 2, 3:
        pass
    if (a):
        pass
    while (b):
        pass
    return (1, 2)


def returns_long() -> tuple[int, ...]:
    return first_value_with_long_name, second_value_with_long_name, third_value_with_long_name


def groups() -> None:
    try:
        cleanup()
    except* ValueError as error:
        handle(error)
    except* (KeyError, TypeError):
        pass
    try:
        cleanup()
    except KeyError, TypeError:
        pass
