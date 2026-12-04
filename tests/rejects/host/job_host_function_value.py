# error: 7:9: total can only be called here
from snakehead import jobs
from tables import total


def count(key: str) -> int:
    f = total
    return f({key: 1})


def main() -> None:
    j = jobs.submit(count, "a")
    print(j.result())
