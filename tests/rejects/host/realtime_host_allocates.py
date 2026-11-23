# error: 8:12: calls the host function fresh_task, which allocates (@allocates)
from snakehead import realtime
from tasks import Task, fresh_task


@realtime
def spawn() -> Task:
    return fresh_task()
