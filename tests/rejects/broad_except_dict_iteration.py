# error: 8:5: except Exception around code that can fault
def double(d: dict[int, int]) -> None:
    # gaining keys while iterating faults as CPython raises RuntimeError
    try:
        for k in d:
            if k < 10:
                d[k * 10] = 0
    except Exception:
        print("caught")
