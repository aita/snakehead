"""A stub written by hand (no handmade_field.cppm exists): a host class's field of a reference type,
which the stub reader rejects (a script reads and writes a field as the member itself, with no
barrier and no trace)."""
from snakehead.stubs import stubgen

stubgen(
    module_interface="handmade_field.cppm",
    output="handmade_field.pyi",
    module="handmade_field",
)
