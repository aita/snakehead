# expect-helper
"""Imports late from imsh_a, which is still at its import of imsh_b."""
import imsh_a  # noqa: F401

print("imsh_b: start")
from imsh_a import late  # noqa: E402

print(late())
