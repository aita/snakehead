"""Imports m1's name(), which makes it exported: its call names m1's."""
from pk.m1 import R, name


def other(r: R) -> str:
    return name(r)
