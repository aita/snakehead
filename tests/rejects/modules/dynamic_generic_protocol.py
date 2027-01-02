# error: 11:7: Mine does not conform to the Protocol Source[int]: it has no method next
# snakehead: mode=python
from lib import generic_source


class Mine:
    pass


print(generic_source.pull(generic_source.Good()))
print(generic_source.pull(Mine()))
