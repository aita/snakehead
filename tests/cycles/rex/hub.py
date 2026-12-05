"""Imports spoke, then re-exports tools.Tool."""
from spoke import make
from tools import Tool as Tool


def build() -> Tool:
    return make()
