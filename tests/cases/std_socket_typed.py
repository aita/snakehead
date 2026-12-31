# socket in typed code: an address is an Any, narrowed before it is used.
import socket
import threading


def serve(srv: socket.socket) -> None:
    conn, addr = srv.accept()
    with conn:
        while True:
            data = conn.recv(1000)
            if not data:
                break
            conn.sendall(data.upper())


srv = socket.create_server(("127.0.0.1", 0))
t = threading.Thread(target=serve, args=(srv,))
t.start()
name = srv.getsockname()
assert isinstance(name, tuple)
port = name[1]
assert isinstance(port, int)
c = socket.create_connection(("127.0.0.1", port), timeout=5)
c.sendall(b"hello")
print(c.recv(100))
c.shutdown(socket.SHUT_WR)
print(c.recv(100), c.family, repr(c.family), repr(c.type), c.gettimeout())
t.join()
c.close()
srv.close()
print(repr(c))
