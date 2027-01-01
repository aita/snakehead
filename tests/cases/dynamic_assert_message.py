# snakehead: mode=python
"""The message of a failed assert is the exception's argument, whatever it is, and made only then."""
def f(x, m): 
    try:
        assert x, m
    except AssertionError as e: print(repr(e), e, e.args)
f(0, 3); f(0, "a"); f(0, None); f([], (1, 2)); f(1, 2); f(0, ValueError("x"))
def made(): print("made"); return [1]
def g(x):
    try: assert x, made()
    except AssertionError as e: print(e.args)
g(1); g(0)
