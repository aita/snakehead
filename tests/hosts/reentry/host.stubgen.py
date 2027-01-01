"""The reentry test's host API (host.cppm) as the stub host.pyi."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="host.cppm",
    output="host.pyi",
    module="host",
    exclude=["host::frame", "host::faults", "host::first_fault"],
    functions={
        "host::emit": function(reenters=True),
    },
)
