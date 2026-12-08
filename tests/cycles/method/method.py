"""A's top constructs b.K, whose __init__ calls b's f while b is a member of a's import cycle:
the whole of K's __init__ is checked in b's module, so the call of f is b's."""
import a

print("main")
