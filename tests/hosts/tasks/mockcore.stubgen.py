"""The tasks test's host API (mockcore.cppm) as the stub mockcore.pyi."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="mockcore.cppm",
    output="mockcore.pyi",
    module="mockcore",
    exclude=["mockcore::run_frame", "mockcore::install"],
    functions={
        "mockcore::spawn": function(allocates=True),
        "mockcore::sleep": function(allocates=True),
        "mockcore::fetch": function(allocates=True),
    },
)
