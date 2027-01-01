"""The churn test's host API (pool.cppm) as the stub pool.pyi."""
from snakehead.stubs import stubgen

stubgen(
    module_interface="pool.cppm",
    output="pool.pyi",
    module="pool",
    exclude=["pool::released"],
)
