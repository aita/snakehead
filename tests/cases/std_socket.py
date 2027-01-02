# snakehead: mode=python
# socket over the loopback: TCP, UDP and Unix sockets, timeouts, options, makefile(), names and errors, against CPython.
import errno
import os
import socket
import tempfile
import threading
import time


def show(f, *args):
    try:
        r = f(*args)
        print("ok", r if not isinstance(r, socket.socket) else "socket")
    except OSError as e:
        print(type(e).__name__, e.errno, str(e).split(":")[0] if "Errno" in str(e) else e)
    except (TypeError, ValueError, OverflowError) as e:
        print(type(e).__name__, e)


def echo(conn):
    with conn:
        f = conn.makefile("rwb")
        for line in f:
            f.write(b"<" + line.strip() + b">\n")
            f.flush()
        f.close()


def tcp(family, host):
    srv = socket.socket(family, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((host, 0))
    srv.listen()
    port = srv.getsockname()[1]
    print(srv.family == family, srv.family.name, srv.type, srv.proto, len(srv.getsockname()), srv.getsockname()[0])

    seen = []

    def serve():
        for _ in range(3):
            conn, addr = srv.accept()
            seen.append(("from", addr[0], len(addr), conn.gettimeout()))
            echo(conn)

    t = threading.Thread(target=serve)
    t.start()
    with socket.create_connection((host, port), 5) as c:
        with c.makefile("rw", encoding="utf-8", newline="\n") as f:
            f.write("één\n")
            f.flush()
            print(f.readline())
            f.write("two\nthree\n")
            f.flush()
            print(f.readline(), f.readline())
        c.shutdown(socket.SHUT_WR)
        print(c.recv(10))
    c = socket.socket(family)
    print(c.connect_ex((host, port)))
    r = c.makefile("rb")
    c.sendall(b"a" * 5000 + b"\n" + b"b" * 200000 + b"\nxyz\n")
    c.shutdown(socket.SHUT_WR)
    print(len(r.readline()), len(r.readline()), r.read(3), r.read())
    c.close()
    print(c.fileno() >= 0, r.closed)
    r.close()
    print(c.fileno(), r.closed)
    c = socket.create_connection((host, port))
    big = bytearray(300000)
    c.sendall(bytearray(b"q" * 299999))
    c.send(b"\n")
    got = 0
    while got < 300002:
        n = c.recv_into(big if got == 0 else bytearray(70000), 70000)
        got += n
    print(got, big[:3])
    c.close()
    t.join()
    print(seen)
    srv.close()
    show(srv.accept)
    show(c.recv, 3)
    s = socket.socket(family)
    show(s.connect, (host, port))
    print(errno.errorcode[s.connect_ex((host, port))] in ("ECONNREFUSED", "ECONNABORTED"))
    s.close()


def udp(family, host):
    a = socket.socket(family, socket.SOCK_DGRAM)
    b = socket.socket(family, socket.SOCK_DGRAM)
    a.bind((host, 0))
    b.bind((host, 0))
    print(a.sendto(b"one", b.getsockname()), b.recvfrom(100)[0])
    print(a.sendto(b"", 0, b.getsockname()), b.recvfrom(100) == (b"", a.getsockname()))
    a.connect(b.getsockname())
    a.send(b"three")
    buf = bytearray(10)
    print(b.recvfrom_into(buf)[0], bytes(buf), a.getpeername() == b.getsockname())
    b.settimeout(0.05)
    show(b.recv, 10)
    show(b.recvfrom, 10)
    b.setblocking(False)
    show(b.recv, 10)
    print(b.gettimeout(), b.getblocking(), b.timeout)
    a.close()
    b.close()


def unix():
    d = tempfile.mkdtemp()
    path = os.path.join(d, "s")
    s = socket.socket(socket.AF_UNIX)
    print(repr(s.getsockname()))
    s.bind(path)
    s.listen(1)
    print(s.getsockname() == path)
    c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    c.connect(path)
    conn, addr = s.accept()
    print(repr(addr), c.getpeername() == path)
    c.sendall(b"x")
    print(conn.recv(5))
    r, w = os.pipe()
    print(socket.send_fds(c, [b"fd", b"s"], [w]))
    data, fds, flags, _ = socket.recv_fds(conn, 100, 4)
    print(data, len(fds), flags)
    os.write(fds[0], b"through")
    print(os.read(r, 100))
    for fd in (r, w, fds[0]):
        os.close(fd)
    for x in (s, c, conn):
        x.close()
    os.unlink(path)
    with socket.socket(socket.AF_UNIX) as n:
        show(n.bind, "x" * 200)
    n = socket.socket(socket.AF_UNIX)
    n.bind(b"\0snk-abstract-" + str(os.getpid()).encode())
    print(n.getsockname()[:14])
    n.close()
    os.rmdir(d)
    a, b = socket.socketpair()
    a.settimeout(0.02)
    t0 = time.monotonic()
    show(a.recv, 1)
    print(0.015 < time.monotonic() - t0 < 5)
    a.sendall(b"pair")
    print(b.recv(10, socket.MSG_PEEK), b.recv(2), b.recv(10), repr(a.family), a.family == 1)
    print(a.sendmsg([b"ab", bytearray(b"cd")]), b.recvmsg(3), b.recvmsg(10, 100))
    d2 = b.dup()
    b.close()
    d2.sendall(b"dup")
    print(a.recv(10))
    fd = d2.detach()
    print(d2.fileno(), fd >= 0)
    e = socket.socket(fileno=fd)
    print(e.family, e.type, e.proto)
    e.close()
    print(a.recv(10))
    show(a.send, b"z")
    a.close()


def bad():
    s = socket.socket()
    show(s.bind, "x")
    show(s.bind, ("127.0.0.1",))
    show(s.bind, ("127.0.0.1", 70000))
    show(s.bind, ("127.0.0.1", "1"))
    show(s.connect, (3, 4))
    show(s.recv, -1)
    show(s.send, "text")
    show(s.settimeout, -1)
    show(s.settimeout, "a")
    show(s.getpeername)
    show(s.getsockopt, 999, 1)
    show(s.makefile, "a")
    show(s.makefile, "r", 0)
    s.close()
    show(socket.socket, 12345)
    show(socket.inet_aton, "1.2.3.400")
    show(socket.inet_pton, socket.AF_INET, "1.2")
    show(socket.inet_ntoa, b"123")
    show(socket.inet_ntop, 99, b"123")
    show(socket.htons, 70000)
    show(socket.htons, -1)
    show(socket.getservbyname, "nonesuch")
    show(socket.if_nametoindex, "nonesuch")
    for args in [("300.1.1.1", 80, 0, 0, 0, socket.AI_NUMERICHOST), ("x", "y", 77)]:
        try:
            socket.getaddrinfo(*args)
        except socket.gaierror as e:
            print("gaierror", e.args, e.errno == socket.EAI_NONAME, isinstance(e, OSError))


tcp(socket.AF_INET, "127.0.0.1")
six = True
try:
    with socket.socket(socket.AF_INET6) as probe:
        probe.bind(("::1", 0))
except OSError:
    six = False
if six:
    tcp(socket.AF_INET6, "::1")
udp(socket.AF_INET, "127.0.0.1")
if six:
    udp(socket.AF_INET6, "::1")
if os.name == "posix":   # (CPython has no AF_UNIX on Windows)
    unix()
bad()
print(socket.getaddrinfo("127.0.0.1", 80, type=socket.SOCK_STREAM))
# (by the families' names: their numbers here are Linux's on every system)
print([(f.name, *rest) for f, *rest in socket.getaddrinfo("::1", "80", 0, socket.SOCK_DGRAM) + socket.getaddrinfo(None, 0, socket.AF_INET, 1, 0, socket.AI_PASSIVE)])
print(socket.gethostbyname("127.0.0.1"), len(socket.gethostname()) > 0)
if os.name == "posix":
    print(socket.gethostname() == open("/proc/sys/kernel/hostname").read().strip())
print(socket.getnameinfo(("127.0.0.1", 80), socket.NI_NUMERICHOST | socket.NI_NUMERICSERV))
print(socket.inet_aton("1.2.3.4"), socket.inet_ntoa(b"\1\2\3\4"), socket.inet_pton(socket.AF_INET6, "::1"), socket.inet_ntop(socket.AF_INET6, b"\0" * 15 + b"\2"))
print(socket.htons(1), socket.ntohl(1), socket.getdefaulttimeout(), socket.has_ipv6, socket.timeout is TimeoutError, socket.error is OSError)
if os.name == "posix":
    print("lo" in [n for _, n in socket.if_nameindex()], socket.if_indextoname(socket.if_nametoindex("lo")))
socket.setdefaulttimeout(3)
s = socket.socket()
print(s.gettimeout(), s.getsockopt(socket.SOL_SOCKET, socket.SO_TYPE), s.getsockopt(socket.SOL_SOCKET, socket.SO_TYPE, 4), s.get_inheritable())
s.set_inheritable(True)
s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, True)
s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, b"\1\0\0\0\0\0\0\0")
print(s.get_inheritable(), s.getsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY), s.getsockopt(socket.SOL_SOCKET, socket.SO_LINGER, 8))
print(repr(s)[:17], repr(s)[repr(s).index(","):])
s.close()
