# snakehead: mode=python
# A thread that waits in accept(), recv(), recvfrom() or connect holds up neither the others nor a collection.
import gc
import socket
import threading
import time


def garbage(n):
    total = 0
    for i in range(n):
        x = [i, [i], {"a": i}]
        total += len(x)
    return total


a, b = socket.socketpair()
srv = socket.create_server(("127.0.0.1", 0))
u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
u.bind(("127.0.0.1", 0))
out = []
lock = threading.Lock()


def note(x):
    with lock:
        out.append(x)


def reading():
    note(("recv", a.recv(10)))


def accepting():
    conn, _ = srv.accept()
    note(("accept", conn.recv(10)))
    conn.close()


def datagram():
    note(("recvfrom", u.recvfrom(10)[0]))


def working():
    note(("work", garbage(20000)))


threads = [threading.Thread(target=reading), threading.Thread(target=accepting), threading.Thread(target=datagram)]
for t in threads:
    t.start()
time.sleep(0.05)
start = time.monotonic()
work = [threading.Thread(target=working) for _ in range(2)]
for t in work:
    t.start()
for t in work:
    t.join()
for _ in range(3):
    gc.collect()
print(out, time.monotonic() - start < 10)
b.sendall(b"one")
c = socket.create_connection(srv.getsockname())
c.sendall(b"two")
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.sendto(b"three", u.getsockname())
for t in threads:
    t.join()
print(sorted(out, key=str))
for x in (a, b, srv, u, c, s):
    x.close()

# many at once, each with a thread of its own
srv = socket.create_server(("127.0.0.1", 0), backlog=50)


def one(conn):
    with conn, conn.makefile("rb") as f:
        line = f.readline()
        conn.sendall(line[::-1])


def serve(n):
    ts = []
    for _ in range(n):
        conn, _ = srv.accept()
        t = threading.Thread(target=one, args=(conn,))
        t.start()
        ts.append(t)
    for t in ts:
        t.join()


def client(i):
    with socket.create_connection(srv.getsockname()) as c:
        c.sendall(("client %d\n" % i).encode())
        got = b""
        while True:
            more = c.recv(100)
            if not more:
                break
            got += more
        garbage(1000)
        note(got)


out.clear()
t = threading.Thread(target=serve, args=(20,))
t.start()
ts = [threading.Thread(target=client, args=(i,)) for i in range(20)]
for x in ts:
    x.start()
for x in ts:
    x.join()
t.join()
srv.close()
print(sorted(out))
