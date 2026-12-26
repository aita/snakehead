# SPDX-License-Identifier: MIT
# Jobs in a list, each with a state above it and a step below it: a scheduler runs the first that is not waiting,
# and a step gives the job to run next. No hints.
#
# Also the program of a known fault of the inference of dynamic code, which is not this test's to check: with
# `# snakehead: dynamic` as its first line, `snakehead check --show-inferred` leaves 7 of its 73 names an Any; with
# the one right hint `def run_job(self) -> 'Job | None':` added, 24 of 72. A right hint must never leave more.


class State:
    def __init__(self):
        self.pending = True
        self.waiting = False
        self.held = False

    def set_pending(self):
        self.pending = True
        self.waiting = False
        self.held = False
        return self

    def set_waiting(self):
        self.pending = False
        self.waiting = True
        self.held = False
        return self

    def set_running(self):
        self.pending = False
        self.waiting = False
        self.held = False
        return self

    def held_or_waiting(self):
        return self.held or (not self.pending and self.waiting)

    def waiting_with_work(self):
        return self.pending and self.waiting and not self.held


class Item:
    def __init__(self, link, ident):
        self.link = link
        self.ident = ident
        self.count = 0

    def append_to(self, head):
        self.link = None
        if head is None:
            return self
        p = head
        while p.link is not None:
            p = p.link
        p.link = self
        return head


class Area:
    def __init__(self):
        self.table = [None] * 6
        self.head = None
        self.holds = 0
        self.queued = 0


area = Area()


class Job(State):
    def __init__(self, ident, priority, work, state):
        self.link = area.head
        self.ident = ident
        self.priority = priority
        self.work = work
        self.pending = state.pending
        self.waiting = state.waiting
        self.held = state.held
        area.head = self
        area.table[ident] = self

    def step(self, item):
        raise NotImplementedError

    def add_item(self, item, old):
        if self.work is None:
            self.work = item
            self.pending = True
            if self.priority > old.priority:
                return self
        else:
            item.append_to(self.work)
        return old

    def run_job(self):
        if self.waiting_with_work():
            item = self.work
            self.work = item.link
            if self.work is None:
                self.set_running()
            else:
                self.set_pending()
        else:
            item = None
        return self.step(item)

    def wait(self):
        self.waiting = True
        return self

    def hold(self):
        area.holds += 1
        self.held = True
        return self.link

    def release(self, ident):
        j = self.find(ident)
        j.held = False
        if j.priority > self.priority:
            return j
        return self

    def queue(self, item):
        j = self.find(item.ident)
        area.queued += 1
        item.link = None
        item.ident = self.ident
        return j.add_item(item, self)

    def find(self, ident):
        j = area.table[ident]
        if j is None:
            raise Exception("no job %d" % ident)
        return j


class Idle(Job):
    def __init__(self, ident, rounds, state):
        Job.__init__(self, ident, 0, None, state)
        self.rounds = rounds
        self.turn = 1

    def step(self, item):
        self.rounds -= 1
        if self.rounds == 0:
            return self.hold()
        self.turn = 3 - self.turn
        return self.release(2 + self.turn)


class Worker(Job):
    def __init__(self, ident, priority, work, state):
        Job.__init__(self, ident, priority, work, state)
        self.to = 3

    def step(self, item):
        if item is None:
            return self.wait()
        self.to = 7 - self.to
        item.ident = self.to
        item.count = 0
        return self.queue(item)


class Device(Job):
    def __init__(self, ident, priority, state):
        Job.__init__(self, ident, priority, None, state)
        self.kept = None

    def step(self, item):
        if item is None:
            item = self.kept
            if item is None:
                return self.wait()
            self.kept = None
            item.ident = 2
            return self.queue(item)
        self.kept = item
        return self.hold()


def schedule():
    j = area.head
    while j is not None:
        if j.held_or_waiting():
            j = j.link
        else:
            j = j.run_job()


def main():
    Idle(1, 2000, State().set_running())
    work = Item(None, 0)
    work = Item(work, 0)
    Worker(2, 1000, work, waiting_with_work())
    Device(3, 4000, State().set_waiting())
    Device(4, 5000, State().set_waiting())
    schedule()
    print(area.holds, area.queued)


def waiting_with_work():
    s = State()
    s.pending = True
    s.waiting = True
    s.held = False
    return s


main()
