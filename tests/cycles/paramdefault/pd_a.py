"""Imports pd_b before binding x, which pd_b's parameter default reads while this module is
still at its import."""
import pd_b  # noqa: F401

x: int = 1
