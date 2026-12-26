"""What the program's module says when it is called too early."""
import reads_called_api


def go():
    try:
        return reads_called_api.val()
    except Exception as e:
        return type(e).__name__, str(e)
