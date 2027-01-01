"""The counter test's host API (counter.hpp) as the stub counter.pyi."""
from snakehead.stubs import stubgen

stubgen(
    header="counter.hpp",
    namespace="counter",
    output="counter.pyi",
    module="counter",
)
