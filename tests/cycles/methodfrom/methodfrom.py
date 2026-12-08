"""A's top constructs b.K, whose __init__ does `from a import x` while a is a member of b's
import cycle: the import copies a's x, checked in b's module."""
import a

print("main")
