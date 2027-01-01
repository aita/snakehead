# snakehead: mode=python
# A dataclass of a function with a default_factory=lambda.
from dataclasses import dataclass, field
def nested():
    @dataclass
    class T:
        z: list = field(default_factory=lambda: [1, 2])
    a = T(); b = T(); a.z.append(3)
    return a.z, b.z
print(nested())
