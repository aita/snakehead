"""A stub written by hand (no handmade_badbase.cppm exists): a class whose base is neither a class
of the stub nor a built-in exception, which the stub reader rejects."""
from snakehead.stubs import stubgen

stubgen(
    module_interface="handmade_badbase.cppm",
    output="handmade_badbase.pyi",
    module="handmade_badbase",
)
