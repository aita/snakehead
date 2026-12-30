"""Code without hints: a function that nothing calls is left out of its module (spare in unused.py), and one at the same line of another
module is not (used in used.py)."""
import unused
import used

print(unused.kept(2), used.used(3))
