# snakehead: mode=python
import socket
import socketserver
import threading


class Upper(socketserver.StreamRequestHandler):
    def handle(self):
        while True:
            line = self.rfile.readline().strip()
            if not line:
                break
            self.wfile.write(line.upper() + b"\n")


class Packet(socketserver.DatagramRequestHandler):
    def handle(self):
        self.wfile.write(self.rfile.read()[::-1])


class Broken(socketserver.BaseRequestHandler):
    def handle(self):
        raise KeyError("in the handler")


class Quiet(socketserver.TCPServer):
    allow_reuse_address = True
    errors = 0

    def handle_error(self, request, client_address):
        self.errors += 1

    def verify_request(self, request, client_address):
        return self.errors < 2


for cls in (socketserver.TCPServer, socketserver.ThreadingTCPServer):
    with cls(("127.0.0.1", 0), Upper) as server:
        t = threading.Thread(target=server.serve_forever)
        t.start()
        clients = [socket.create_connection(server.server_address) for _ in range(3 if cls is socketserver.ThreadingTCPServer else 1)]
        for i, c in enumerate(reversed(clients)):
            c.sendall(("line %d\n" % i).encode())
            print(c.recv(100))
        for c in clients:
            c.close()
        server.shutdown()
        t.join()
with socketserver.UDPServer(("127.0.0.1", 0), Packet) as server:
    c = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    c.sendto(b"abc", server.server_address)
    server.handle_request()
    print(c.recv(10))
    server.timeout = 0.01
    server.handle_request()
    c.close()
server = Quiet(("127.0.0.1", 0), Broken)
for _ in range(3):
    c = socket.create_connection(server.server_address)
    server.handle_request()
    print(c.recv(5), server.errors)
    c.close()
server.server_close()
print(server.fileno())
