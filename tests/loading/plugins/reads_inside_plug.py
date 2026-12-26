"""What the program's module says when it is called too early."""
import reads_inside_api


def go():
    try:
        return reads_inside_api.val()
    except Exception as e:
        return type(e).__name__, str(e).split(" (")[0]   # (CPython may add a guess about the file)
