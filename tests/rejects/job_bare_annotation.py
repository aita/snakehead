# error: 5:13: write jobs.Job[T], T the type of the job's result
from snakehead import jobs


def wait(j: jobs.Job) -> None:
    j.result()
