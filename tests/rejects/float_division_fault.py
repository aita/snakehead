# error: 5:5: except Exception around code that can fault
def f(a: float, b: float) -> float:
    try:
        return a / b
    except Exception:
        return 0.0
