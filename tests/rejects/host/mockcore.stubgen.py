"""The tasks test's host API (tests/hosts/tasks/mockcore.cppm), read from its own stub."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="../../hosts/tasks/mockcore.cppm",
    output="../../hosts/tasks/mockcore.pyi",
    module="mockcore",
    exclude=["mockcore::run_frame", "mockcore::install"],
    functions={
        "mockcore::spawn": function(allocates=True),
        "mockcore::sleep": function(allocates=True),
        "mockcore::fetch": function(allocates=True),
    },
)
