"""The nodes test's host API (tests/hosts/reentry/host.cppm), read from its own stub."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="../../hosts/reentry/host.cppm",
    output="../../hosts/reentry/host.pyi",
    module="host",
    exclude=["host::frame", "host::faults", "host::first_fault"],
    functions={
        "host::emit": function(reenters=True),
    },
)
