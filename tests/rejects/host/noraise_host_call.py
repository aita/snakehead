# error: 8:12: spawn is claimed @noraise (line 6), but this calls the host function fresh_task, which may raise Exception
from snakehead.pragma import noraise
from tasks import Task, fresh_task


@noraise
def spawn() -> Task:
    return fresh_task()
