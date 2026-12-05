"""Imports count while counter_a is still initialising: CPython copies 0."""
from counter_a import count

first: int = count
