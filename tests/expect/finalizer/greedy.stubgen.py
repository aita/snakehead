"""The finalizer check's host API (greedy.cppm) as the stub greedy.pyi."""
from snakehead.stubs import stubgen

stubgen(
    module_interface="greedy.cppm",
    output="greedy.pyi",
    module="greedy",
)
