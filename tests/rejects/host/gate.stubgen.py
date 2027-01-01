"""The boundary test's host API, read from its own stub (tests/hosts/boundary/gate.pyi)."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="../../hosts/boundary/gate.cppm",
    output="../../hosts/boundary/gate.pyi",
    module="gate",
    functions={
        "gate::hook": function(allocates=True),
        "gate::steady": function(allocates=True),
        "gate::run_hook": function(reenters=True),
        "gate::Hook::score": function(noraise=True),
    },
)
