import http.client
import http.server
import threading


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        body = f"hello {self.path}".encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, format: str, *args: object) -> None:
        pass


with http.server.HTTPServer(("127.0.0.1", 0), Handler) as server:
    t = threading.Thread(target=server.handle_request)
    t.start()
    c = http.client.HTTPConnection("127.0.0.1", server.server_port)
    c.request("GET", "/x")
    r = c.getresponse()
    print(r.status, r.reason, r.read())
    t.join()
    c.close()
