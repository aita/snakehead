"""The boundary test's host API (gate.cppm) as the stub gate.pyi."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="gate.cppm",
    output="gate.pyi",
    module="gate",
    functions={
        "gate::hook": function(allocates=True),
        "gate::steady": function(allocates=True),
        "gate::run_hook": function(reenters=True),
        "gate::Hook::score": function(noraise=True),
    },
)
