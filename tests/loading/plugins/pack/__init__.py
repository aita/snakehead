from .inner import helper
from . import inner

print("pack made", inner.helper(1))


def register(app):
    return app.add("pack", helper)
