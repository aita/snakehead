# snakehead: dynamic
"""Dicts of dynamic code given to typed code: a warning where it changes its copy."""

import filled

d = {"a": 1}
filled.fill(d)
filled.through(d)
filled.maybe(d)
filled.Box(d).put()
print(filled.total(d))
filled.fill({"b": 2})
filled.fill(dict(d))
print(filled.total(d))
