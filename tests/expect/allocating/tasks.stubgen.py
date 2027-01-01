"""The entries test's host API, read from its own stub (tests/hosts/entries/tasks.pyi)."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="../../hosts/entries/tasks.cppm",
    output="../../hosts/entries/tasks.pyi",
    module="tasks",
    functions={"tasks::fresh_task": function(allocates=True)},
)
