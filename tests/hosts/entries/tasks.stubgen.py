"""The entries test's host API (tasks.cppm) as the stub tasks.pyi."""
from snakehead.stubs import function, stubgen

stubgen(
    module_interface="tasks.cppm",
    output="tasks.pyi",
    module="tasks",
    functions={"tasks::fresh_task": function(allocates=True)},
)
