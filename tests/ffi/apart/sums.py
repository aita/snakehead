"""Functions without hints that call C (apart.py)."""
from _tiny_pointers import ffi, lib
from _tiny_words import lib as words


def total(n):
    xs = ffi.new("int32_t[]", n)
    lib.tiny_fill(xs, n, 1)
    return lib.tiny_sum(xs, n)


def minus(n):
    return words.word_minus(n)
