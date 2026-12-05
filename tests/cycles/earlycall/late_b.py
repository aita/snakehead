"""Calls get() at its top, which reads late_a.LIMIT."""
import late_a


def get() -> int:
    return late_a.LIMIT


START = 2
TOTAL = get()
