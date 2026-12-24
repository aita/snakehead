# error: 3:12: import curses in a try: CPython has this module and Snakehead does not
try:
    import curses

    HAVE = True
except ImportError:
    HAVE = False
print(HAVE)
