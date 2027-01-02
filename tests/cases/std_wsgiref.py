# snakehead: mode=python
# wsgiref: a server with applications of the program's, handlers, headers, the helpers and the validator, against CPython.
import http.client
import io
import threading
from wsgiref import simple_server, util
from wsgiref.handlers import SimpleHandler
from wsgiref.headers import Headers
from wsgiref.validate import validator


class Quiet(simple_server.WSGIRequestHandler):
    logged = []

    def log_message(self, format, *args):
        self.logged.append(format % args)

    def get_stderr(self):
        return errors


class Closing:
    def __init__(self, parts):
        self.parts = parts

    def __iter__(self):
        for p in self.parts:
            yield p

    def close(self):
        print("closed")


errors = io.StringIO()


def app(environ, start_response):
    path = environ["PATH_INFO"]
    if path == "/gen":
        start_response("200 OK", [("Content-Type", "text/plain")])
        return Closing([b"one,", b"two"])
    if path == "/write":
        write = start_response("200 OK", [("Content-Type", "text/plain"), ("X-Mine", "yes")])
        write(b"written ")
        return [b"and given"]
    if path == "/fail":
        raise RuntimeError("no luck")
    if path == "/body":
        data = environ["wsgi.input"].read(int(environ["CONTENT_LENGTH"]))
        start_response("201 Created", [("Content-Type", environ["CONTENT_TYPE"])])
        return [data[::-1]]
    shown = [environ[k] for k in ("REQUEST_METHOD", "SCRIPT_NAME", "PATH_INFO", "QUERY_STRING", "SERVER_PROTOCOL", "HTTP_X_A", "wsgi.url_scheme", "wsgi.multithread")]
    start_response("200 OK", [("Content-Type", "text/plain; charset=utf-8")])
    return [repr(shown).encode()]


def ask(port, method, path, body=None, headers=None):
    c = http.client.HTTPConnection("127.0.0.1", port)
    c.request(method, path, body, headers or {})
    r = c.getresponse()
    print(r.status, r.reason, [(k, v) for k, v in r.getheaders() if k not in ("Date", "Server")], r.read())
    c.close()


def server():
    with simple_server.make_server("127.0.0.1", 0, validator(app), handler_class=Quiet) as s:
        t = threading.Thread(target=s.serve_forever)
        t.start()
        ask(s.server_port, "GET", "/a%20b?q=1", headers={"X-A": "v"})
        ask(s.server_port, "GET", "/gen")
        ask(s.server_port, "GET", "/write")
        ask(s.server_port, "POST", "/body", b"12345", {"Content-Type": "text/x"})
        ask(s.server_port, "GET", "/fail")
        s.set_app(simple_server.demo_app)
        c = http.client.HTTPConnection("127.0.0.1", s.server_port)
        c.request("GET", "/demo")
        text = c.getresponse().read().decode()
        print(text.splitlines()[0], "PATH_INFO = '/demo'" in text.splitlines())
        c.close()
        s.shutdown()
        t.join()
    print([x.rsplit(" ", 1)[0] if "demo" in x else x for x in Quiet.logged])
    print(errors.getvalue().splitlines()[-1])


def handler():
    out = io.BytesIO()
    err = io.StringIO()
    environ = {}
    util.setup_testing_defaults(environ)
    h = SimpleHandler(io.BytesIO(b"in"), out, err, environ, multithread=False)
    h.origin_server = False
    h.run(lambda e, start: [start("200 OK", [("A", "b")]) and b"" or b"", b"x", e["wsgi.input"].read(2)])
    print(out.getvalue(), repr(err.getvalue()))
    for bad in ([("200 OK", [("Connection", "x")])], [("20 OK", [])], [("abc OK", [])], [("200OK", [])], [("200 OK", [("a", "b\n")])], [("200 OK", [("a", 5)])]):
        h = SimpleHandler(io.BytesIO(), io.BytesIO(), err, dict(environ))
        try:
            h.start_response(bad[0][0], bad[0][1])
        except (AssertionError, ValueError) as e:
            print(type(e).__name__, e)


def headers():
    h = Headers([("A", "1"), ("b", "2"), ("a", "3")])
    print(len(h), h["a"], h["none"], h.get_all("A"), "B" in h, h.keys(), h.values(), h.items())
    h["A"] = "4"
    del h["b"]
    h.add_header("Content-Disposition", "attachment", filename='a "b".gif', x_y=None)
    print(h.setdefault("C", "5"), h.setdefault("c", "6"), repr(h), str(h).splitlines(), h.__bytes__()[:7])


def helpers():
    env = {"wsgi.url_scheme": "http", "SERVER_NAME": "host", "SERVER_PORT": "8080", "SCRIPT_NAME": "/app", "PATH_INFO": "/x//./y/z é", "QUERY_STRING": "q=1"}
    print(util.application_uri(env), util.request_uri(env), util.request_uri(env, False))
    while True:
        name = util.shift_path_info(env)
        print(repr(name), env["SCRIPT_NAME"], env["PATH_INFO"])
        if not name:
            break
    print(util.guess_scheme({"HTTPS": "on"}), util.guess_scheme({}), util.is_hop_by_hop("TE"), util.is_hop_by_hop("X"))
    print([x for x in util.FileWrapper(io.BytesIO(b"abcdefg"), 3)])


def answering(status, given, result):
    def answer(environ, start_response):
        start_response(status, given)
        return result

    return answer


def invalid():
    env = {"QUERY_STRING": ""}
    util.setup_testing_defaults(env)

    def start(status, headers, exc_info=None):
        return print

    cases = [("200 OK", [("Content-Type", "text/plain")], None), ("200 OK", [], [b""]), ("2 OK", [("Content-Type", "a/b")], [b""]),
             ("200 OK", [("Content Type", "a/b")], [b""]), ("204 No Content", [("Content-Type", "a/b")], [b""]), ("200 OK", [("Content-Type", "a/b")], ["text"]),
             ("200 OK", [("Content-Type", "a/b")], b"bytes")]
    for status, given, result in cases:
        try:
            found = validator(answering(status, given, result))(dict(env), start)
            try:
                print([x for x in found])
            finally:
                found.close()
        except AssertionError as e:
            print("AssertionError", e)


server()
handler()
headers()
helpers()
invalid()
