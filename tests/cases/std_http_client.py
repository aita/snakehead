# snakehead: mode=python
import http.client
import socket
import threading

srv = socket.create_server(("127.0.0.1", 0))


def serve():
    conn, _ = srv.accept()
    f = conn.makefile("rb")
    for reply in (b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\nX-A: 1\r\nX-A: 2\r\nContent-Type: text/html; charset=UTF-8\r\n\r\nhello",
                  b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nab\ncd\r\n3\r\n\nxy\r\n0\r\n\r\n",
                  b"HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\nnothing here"):
        head = []
        while True:
            line = f.readline()
            if line in (b"\r\n", b""):
                break
            head.append(line)
        n = [int(h.split(b":")[1]) for h in head if h.lower().startswith(b"content-length")]
        body = f.read(n[0]) if n else b""
        print(head, body)
        conn.sendall(reply)
    f.close()
    conn.close()


t = threading.Thread(target=serve)
t.start()
c = http.client.HTTPConnection("127.0.0.1", srv.getsockname()[1])
c.request("GET", "/a?b=c", headers={"Accept": "*/*", "Host": "test"})
r = c.getresponse()
print(r.status, r.reason, r.version, r.getheaders(), r.getheader("x-a"), r.getheader("none", 5), r.headers.get_content_charset(), r.headers["content-length"])
print(r.read(2), r.read(), r.read(), r.isclosed())
c.request("POST", "/p", body="text", headers={"Host": "test"})
r = c.getresponse()
print(r.status, r.chunked, r.readline(), r.read(1), r.readline(), r.readline())
c.request("PUT", "/q", body=b"123", headers={"Host": "test"})
r = c.getresponse()
print(r.status, r.reason, r.will_close, r.read(), http.client.NOT_FOUND, http.client.responses[404], str(r.headers))
r.close()
c.close()
t.join()
srv.close()
for bad in ("a b", "x\r\ny"):
    try:
        http.client.HTTPConnection("x").putrequest("GET", bad)
    except http.client.InvalidURL as e:
        print(e)
try:
    c.getresponse()
except http.client.ResponseNotReady as e:
    print(type(e).__name__, e)
