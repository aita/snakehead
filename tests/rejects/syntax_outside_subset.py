# error: 3:11: invalid syntax (or syntax outside the subset)
def f(x: int) -> int:
    match x:
        case 1:
            return 0
    return 1
