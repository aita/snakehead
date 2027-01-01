"""Nothing here has a hint, and items is an empty list; quad() calls nb back."""
import nb

items = []


def double(n):
    return n + n


def quad(n):
    return nb.twice(double, n)
