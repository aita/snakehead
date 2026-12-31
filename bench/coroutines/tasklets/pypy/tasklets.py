"""The names of ../tasklets.py from PyPy's own `stackless`, to compare with."""
from stackless import *  # noqa: F403
from stackless import TaskletExit, channel as _channel, getruncount, schedule_remove  # noqa: F401


class channel(_channel):
    def send_exception(self, e):
        super().send_exception(type(e), *e.args)
