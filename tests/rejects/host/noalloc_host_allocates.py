# error: 8:12: calls the host function fresh_task, which allocates (@allocates)
from snakehead.pragma import noalloc
from tasks import Task, fresh_task


@noalloc
def spawn() -> Task:
    return fresh_task()
