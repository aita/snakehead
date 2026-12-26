# SPDX-License-Identifier: MIT
"""A scheduler of tasks: each task keeps a function and a record of its own class; the functions are closures that
use fields only their record's class has. Without hints (tests/flow_test.py)."""

IDLE = 0
WORK = 1
HANDLER = 2
NO_TASK = None
NO_WORK = None


class Record:
    pass


class IdleRecord(Record):
    def __init__(self):
        self.control = 1
        self.count = 40


class WorkRecord(Record):
    def __init__(self):
        self.destination = HANDLER
        self.count = 0


class HandlerRecord(Record):
    def __init__(self):
        self.work_in = NO_WORK
        self.seen = 0


class Packet:
    def __init__(self, link, identity, kind):
        self.link = link
        self.identity = identity
        self.kind = kind
        self.datum = 0
        self.data = [0] * 4


class Task:
    def __init__(self, link, identity, priority, queue, record, fn):
        self.link = link
        self.identity = identity
        self.priority = priority
        self.input = queue
        self.record = record
        self.function = fn
        self.holding = False

    def run(self):
        message = self.input
        if message is not None:
            self.input = message.link
        return self.function(message, self.record)


class Scheduler:
    def __init__(self):
        self.task_list = NO_TASK
        self.current = NO_TASK
        self.table = [NO_TASK] * 4
        self.queue_count = 0
        self.hold_count = 0

    def create(self, identity, priority, queue, record, fn):
        task = Task(self.task_list, identity, priority, queue, record, fn)
        self.task_list = task
        self.table[identity] = task

    def create_idler(self, identity):
        def fn(work, record):
            record.count = record.count - 1
            if record.count == 0:
                return self.hold_self()
            if record.control & 1 == 0:
                record.control = record.control // 2
            else:
                record.control = (record.control // 2) ^ 53256
            return self.release(WORK)

        self.create(identity, 0, NO_WORK, IdleRecord(), fn)

    def create_worker(self, identity, queue):
        def fn(work, record):
            if work is None:
                return self.wait()
            record.destination = HANDLER
            work.identity = record.destination
            for i in range(4):
                record.count = record.count + 1
                work.data[i] = 65 + record.count % 26
            return self.queue_packet(work)

        self.create(identity, 1000, queue, WorkRecord(), fn)

    def create_handler(self, identity):
        def fn(work, record):
            if work is not None:
                record.work_in = work
                record.seen += work.datum + len(work.data)
            return self.wait()

        self.create(identity, 2000, NO_WORK, HandlerRecord(), fn)

    def find(self, identity):
        task = self.table[identity]
        if task is None:
            raise Exception("no task")
        return task

    def hold_self(self):
        self.hold_count += 1
        current = self.current
        if current is None:
            return NO_TASK
        current.holding = True
        return current.link

    def release(self, identity):
        task = self.find(identity)
        task.holding = False
        current = self.current
        if current is not None and task.priority > current.priority:
            return task
        return current

    def wait(self):
        current = self.current
        if current is None:
            return NO_TASK
        return current.link

    def queue_packet(self, packet):
        task = self.find(packet.identity)
        self.queue_count += 1
        packet.link = task.input
        task.input = packet
        return task.link

    def schedule(self):
        self.current = self.task_list
        steps = 0
        while self.current is not None and steps < 400:
            steps += 1
            if self.current.holding:
                self.current = self.current.link
            else:
                self.current = self.current.run()
        return steps


def main():
    s = Scheduler()
    s.create_idler(IDLE)
    s.create_worker(WORK, Packet(Packet(NO_WORK, WORK, 1), WORK, 1))
    s.create_handler(HANDLER)
    print(s.schedule(), s.queue_count, s.hold_count)
    handler = s.find(HANDLER).record
    if isinstance(handler, HandlerRecord):
        print(handler.seen, handler.work_in is not None)


main()
