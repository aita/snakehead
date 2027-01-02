# snakehead: mode=python
# http.server and http.client with each other: a handler of the program's, errors, files and a folder, keep-alive, against CPython.
import functools
import http.client
import http.server
import os
import shutil
import tempfile
import threading

lines = []


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        text = f"{self.command} {self.path} {self.request_version} {self.headers['X-Test']}"
        body = text.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        data = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        self.send_response(201, "Made")
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        for part in (data[:3], data[3:]):
            self.wfile.write(("%x\r\n" % len(part)).encode() + part + b"\r\n")
        self.wfile.write(b"0\r\n\r\n")

    def do_FAIL(self):
        self.send_error(418, "I <am>", "a & b")

    def log_message(self, format, *args):
        lines.append(format % args)


def shown(r):
    out = []
    for k, v in r.getheaders():
        if k not in ("Date", "Last-Modified"):
            out.append((k, v.replace(http.server.BaseHTTPRequestHandler.sys_version, "Python/x")))
    return r.status, r.reason, out


def ask(c, method, path, body=None, headers=None):
    c.request(method, path, body, headers or {})
    r = c.getresponse()
    print(method, path, shown(r))
    data = r.read()
    print("   ", data if len(data) < 900 else (len(data), data[:20]))
    return r


def running(server):
    t = threading.Thread(target=server.serve_forever)
    t.start()
    return t


def own():
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        t = running(server)
        print(server.server_port == server.server_address[1], server.server_name != "")
        c = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=10)
        ask(c, "GET", "/one?x=1", headers={"X-Test": "yes"})
        ask(c, "POST", "/p", b"0123456789")
        ask(c, "POST", "/q", "text")
        ask(c, "FAIL", "/")
        ask(c, "NONE", "/")
        c.close()
        c = http.client.HTTPConnection("127.0.0.1", server.server_port)
        c.putrequest("GET", "/raw", skip_host=True, skip_accept_encoding=True)
        c.putheader("X-Test", "a", "b")
        c.endheaders()
        r = c.getresponse()
        print(r.read())
        c.close()
        server.shutdown()
        t.join()
    print(lines)


class Files(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format, *args):
        pass


def files():
    folder = tempfile.mkdtemp()
    with open(os.path.join(folder, "a.txt"), "w") as f:
        f.write("text here")
    with open(os.path.join(folder, "big.bin"), "wb") as f:
        f.write(b"z" * 300000)
    os.mkdir(os.path.join(folder, "sub"))
    os.mkdir(os.path.join(folder, "page"))
    with open(os.path.join(folder, "page", "index.html"), "w") as f:
        f.write("<p>index</p>")
    with http.server.HTTPServer(("127.0.0.1", 0), functools.partial(Files, directory=folder)) as server:
        t = running(server)
        when = ""
        for method, path in (("GET", "/a.txt"), ("HEAD", "/a.txt"), ("GET", "/big.bin"), ("GET", "/none"), ("GET", "/sub"), ("GET", "/page/"), ("GET", "/"),
                             ("GET", "/../../a.txt?q#f"), ("GET", "/a.txt/"), ("PUT", "/a.txt")):
            c = http.client.HTTPConnection("127.0.0.1", server.server_port)
            r = ask(c, method, path)
            when = r.getheader("Last-Modified") or when
            c.close()
        c = http.client.HTTPConnection("127.0.0.1", server.server_port)
        ask(c, "GET", "/a.txt", headers={"If-Modified-Since": when})
        c.close()
        server.shutdown()
        t.join()
    shutil.rmtree(folder)


own()
files()
print(http.server.BaseHTTPRequestHandler.responses[404])
