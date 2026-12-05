"""Imports tw_b, calls its f() before binding y, then imports tw_c."""
import tw_b

try:
    print(tw_b.f())
except AttributeError:
    print("tw_a: AttributeError caught")
y: int = 1
import tw_c  # noqa: E402

print("tw_a: end", tw_b.f(), tw_c.g())
