# ssl and socket.makefile() in typed code: a context, its settings and its errors.
import ssl


def show(context: ssl.SSLContext) -> None:
    print(context.verify_mode == ssl.CERT_REQUIRED, context.check_hostname, context.minimum_version is ssl.TLSVersion.TLSv1_2)


client = ssl.create_default_context()
show(client)
client.check_hostname = False
client.verify_mode = ssl.CERT_NONE
show(client)
server = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
show(server)
try:
    server.load_cert_chain("/nonesuch.pem")
except ssl.SSLError as e:
    print("SSLError", e)
except OSError as e:
    print(type(e).__name__, e.errno)
try:
    client.set_ciphers("nonesuch")
except ssl.SSLError as e:
    print("SSLError", e)
print(ssl.OPENSSL_VERSION.startswith("OpenSSL 3"), len(ssl.RAND_bytes(8)), ssl.Purpose.SERVER_AUTH.name)
print(ssl.cert_time_to_seconds("Feb 29 23:59:59 2024 GMT"))
