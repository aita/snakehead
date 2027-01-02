# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""importlib.metadata: a package's directory beside the program."""
import importlib.metadata
from importlib import metadata as md
from importlib.metadata import PackageNotFoundError, entry_points

import dynmetadata_lib

print(dynmetadata_lib.version(), importlib.metadata.version("Made.Up"), md.version("MADE_UP"))
try:
    md.version("nothing-such")
except PackageNotFoundError as e:
    print(e, e.name, type(e), isinstance(e, ImportError))
m = md.metadata("made-up")
print(m["name"], m.get_all("Classifier"), repr(m["Summary"]), repr(m["Description"]), m.json)
for ep in entry_points(group="tools"):
    print(ep, ep.module, ep.attr, ep.extras, ep.dist.name)
print(sorted(entry_points(group="tools").names), len(entry_points(group="no")))
d = md.distribution("made-up")
print([(str(f), f.hash, f.size) for f in d.files], d.requires, md.packages_distributions()["dynmetadata_lib"])
