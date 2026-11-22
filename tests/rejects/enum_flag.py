# error: 2:18: from enum import Flag is not supported yet (only Enum, IntEnum, StrEnum and auto)
from enum import Flag


class Perm(Flag):
    READ = 1
