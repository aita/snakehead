# expect-helper
"""f() reads X, bound by the import of owfr_a below; owfr_a calls f() at its top first."""


def f() -> int:
    # CPython: NameError (X is not bound here yet); Snakehead: AttributeError
    return X


from owfr_a import X  # noqa: E402
