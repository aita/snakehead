# The args of an AssertionError whose text is empty, and names that the runtime's macros have.
SNK_OUT = 3
SNK_ROOTS = 4


def SNK_LOW(SNK_EMPTY_MEMBER: int) -> int:
    SNK_ENTER = SNK_EMPTY_MEMBER + 1
    return SNK_ENTER


def check(ok: bool, text: str) -> None:
    try:
        assert ok, text
        assert ok
        print("held")
    except AssertionError as e:
        print(repr(e), len(e.args), str(e) == text)


check(False, "")
check(False, "text")
check(True, "")
try:
    raise ValueError("")
except ValueError as e:
    print(repr(e), len(e.args))
print(SNK_OUT + SNK_ROOTS, SNK_LOW(5))
