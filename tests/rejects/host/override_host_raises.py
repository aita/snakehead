# error: 10:5: which the host's Task.run does not
from tasks import Task


class Boom(Exception):
    pass


class Loud(Task):
    def run(self) -> None:
        raise Boom()
