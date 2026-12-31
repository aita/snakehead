# wsgiref with a typed application, and a server of our own that answers in threads.
import io
import threading
from collections.abc import Callable
from http.client import HTTPConnection
from http.cookies import SimpleCookie
from socketserver import ThreadingMixIn
from typing import Any
from wsgiref.headers import Headers
from wsgiref.simple_server import WSGIRequestHandler, WSGIServer, make_server
from wsgiref.util import request_uri, setup_testing_defaults


def text(environ: dict[str, Any], key: str) -> str:
    v = environ.get(key, "-")
    return v if isinstance(v, str) else "?"


def app(environ: dict[str, Any], start_response: Callable[[str, list[tuple[str, str]]], Any]) -> list[bytes]:
    path = environ["PATH_INFO"]
    assert isinstance(path, str)
    size = environ.get("CONTENT_LENGTH", "0")
    stream = environ["wsgi.input"]
    body = stream.read(int(size)) if isinstance(size, str) and size and isinstance(stream, io.BufferedReader) else b""
    start_response("200 OK", [("Content-Type", "text/plain; charset=utf-8"), ("X-Path", path)])
    return [f"{text(environ, 'REQUEST_METHOD')} {path}?{text(environ, 'QUERY_STRING')}\n".encode(), body]


class Quiet(WSGIRequestHandler):
    def log_message(self, format: str, *args: Any) -> None:
        pass


class Server(ThreadingMixIn, WSGIServer):
    pass


def ask(port: int, method: str, path: str, body: bytes | None) -> str:
    c = HTTPConnection("127.0.0.1", port, timeout=10)
    c.request(method, path, body)
    r = c.getresponse()
    text = r.read().decode()
    c.close()
    return f"{r.status} {r.reason} {r.getheader('X-Path')} {text!r}"


def main() -> None:
    env: dict[str, Any] = {}
    setup_testing_defaults(env)
    print(request_uri(env))
    got: list[str] = []

    def start(status: str, headers: list[tuple[str, str]]) -> Any:
        got.append(f"{status} {Headers(headers)['x-path']}")
        return None

    print(app(env, start), got)
    with make_server("127.0.0.1", 0, app, handler_class=Quiet) as s:
        port: int = s.server_port
        t = threading.Thread(target=lambda: s.serve_forever())
        t.start()
        print(ask(port, "GET", "/a%20b?q=1", None))
        print(ask(port, "POST", "/p", b"hello"))
        s.shutdown()
        t.join()
    with make_server("127.0.0.1", 0, app, Server, Quiet) as s2:
        port2: int = s2.server_port
        t = threading.Thread(target=lambda: s2.serve_forever())
        t.start()
        out: list[str] = ["", "", "", ""]

        def work(i: int) -> None:
            out[i] = ask(port2, "GET", f"/{i}", None)

        workers = [threading.Thread(target=work, args=(i,)) for i in range(4)]
        for w in workers:
            w.start()
        for w in workers:
            w.join()
        for line in out:
            print(line)
        s2.shutdown()
        t.join()
    jar = SimpleCookie()
    jar["a"] = "b c"
    print(jar.output(), jar["a"].OutputString())


main()
