"""The interrupt check's host API (interrupter.cppm) as the stub interrupter.pyi."""
from snakehead.stubs import stubgen

stubgen(
    module_interface="interrupter.cppm",
    output="interrupter.pyi",
    module="interrupter",
)
