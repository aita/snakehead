"""Defines its own name() and does not import m1's: its call names its own."""
from pk.m1 import R


def name(r: R) -> str:
    return f"m2:{r.n}"


def show(r: R) -> str:
    return name(r)
