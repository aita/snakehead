# error: 6:21: jobs.submit() takes a module-level function by its name
from snakehead import jobs


def main() -> None:
    j = jobs.submit(lambda: 1)
    print(j.result())
