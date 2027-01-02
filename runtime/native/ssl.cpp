// SPDX-License-Identifier: MIT AND PSF-2.0
// Snakehead runtime: TLS over the system's OpenSSL 3 (stdlib/ssl.py; docs/design/socket.md). Built only for a program
// that imports ssl.
//
// Which calls of OpenSSL's are made, what a new context is set to, the loops around SSL_read() and the others, which errors there are
// and their messages are those of CPython 3.14's Modules/_ssl.c.
// Copyright (c) 2001 Python Software Foundation; All Rights Reserved. Used under the PSF License
// Agreement, with the rest of CPython's LICENSE (runtime/LICENSE-CPYTHON in this repository). Changes: C++;
// the descriptor never blocks: each wait is poll()'s, without the connection's lock, so that one thread may read while
// another writes; an error is a reply that the Python module raises.
#ifndef SNAKEHEAD_IN_MODULE   // as a unit of the module, these are in its global module fragment
#include "ssl_system.hpp"

#include "snakehead/os.hpp"
#include "snakehead/snakehead.hpp"
#endif

namespace snakehead::ssl {

namespace {

using native::Failure;
using native::Reply;
using native::Resource;

int c_int(Int n) { return static_cast<int>(n.value()); }

// What `left` of a reply says of a failure: OpenSSL's SSL_ERROR_*, or one of these
constexpr std::int64_t eof_error = 8;            // SSL_ERROR_EOF, CPython's own
constexpr std::int64_t value_error = -1;
constexpr std::int64_t plain_error = -2;         // SSLError(message)
constexpr std::int64_t timed_out = -100;
constexpr std::int64_t interrupted = -101;
constexpr std::int64_t system_error = -1000;     // less the errno

// How a call went, in C++'s memory. `data`: the library's name, the reason's name, and where a certificate was refused its text and number.
struct Outcome {
    bool failed = false;
    std::int64_t code = 0;
    std::string message;
    std::string data;

    bool good() const { return !failed; }
    void fail(std::int64_t c, std::string text)
    {
        failed = true;
        code = c;
        message = std::move(text);
        data.clear();
    }
};

Any reply(const Outcome& o, std::string_view data = {}, std::int64_t value = 0, void* made = nullptr, void (*release)(void*) noexcept = nullptr,
          std::size_t bytes_of = 0)
{
    const str message(o.message);
    const bytes content(o.good() ? data : std::string_view(o.data));
    Resource* resource = nullptr;
    if (made != nullptr) {
        resource = make<Resource>();
        resource->p = made;
        resource->release = release;
        resource->bytes = bytes_of;
        ffi::detail::outside_taken(bytes_of);
    }
    auto* const r = make<Reply>();
    r->failure = o.good() ? Failure::none : Failure::module_error;
    r->left = o.good() ? value : o.code;
    r->message = snakehead::stored_new(r, message);
    r->data = snakehead::stored_new(r, content);
    r->made = snakehead::stored_new(r, resource);
    return Any::of_object(&Reply::descriptor, r);
}

struct Context {
    SSL_CTX* ctx = nullptr;
    int protocol = 0;
    std::string alpn;       // as the protocol has it, for a server's choice
    BIO* keylog = nullptr;
    os::mutex keylog_lock;

    ~Context()
    {
        SSL_CTX_free(ctx);
        BIO_free_all(keylog);
    }
};
using Held = std::shared_ptr<Context>;

struct Connection {
    SSL* ssl = nullptr;
    Held context;
    socket::Handle fd;
    std::string hostname;
    bool address = false;   // hostname is an IP address
    bool seen_zero = false;
    os::mutex lock;   // one call of OpenSSL's at a time

    ~Connection() { SSL_free(ssl); }
};

void release_context(void* p) noexcept { delete static_cast<Held*>(p); }
void release_connection(void* p) noexcept { delete static_cast<Connection*>(p); }
void release_session(void* p) noexcept { SSL_SESSION_free(static_cast<SSL_SESSION*>(p)); }

Context* context_of(const Any& a)
{
    Resource* const r = native::resource_of(a, &release_context);
    return r == nullptr ? nullptr : static_cast<Held*>(r->p)->get();
}

void put(std::string& to, std::string_view text)
{
    const auto n = static_cast<std::uint32_t>(text.size());
    to.append(reinterpret_cast<const char*>(&n), 4).append(text);
}
void put(std::string& to, std::int64_t n) { put(to, std::string_view(std::to_string(n))); }

// "certificate verify failed": CERTIFICATE_VERIFY_FAILED, OpenSSL's name of the reason
std::string mnemonic(const char* text)
{
    std::string s(text);
    if (s.starts_with("ssl/tls alert"))   // (OpenSSL 3.2's text for what is SSLV3_ALERT_* still)
        s.replace(0, 7, "sslv3");
    for (char& c : s)
        c = c >= 'a' && c <= 'z' ? static_cast<char>(c - 'a' + 'A') : (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ? c : '_';
    return s;
}
const char* library_name(int lib)
{
    switch (lib) {
    case ERR_LIB_SSL: return "SSL";
    case ERR_LIB_X509: return "X509";
    case ERR_LIB_X509V3: return "X509V3";
    case ERR_LIB_PEM: return "PEM";
    case ERR_LIB_ASN1: return "ASN1";
    case ERR_LIB_EVP: return "EVP";
    case ERR_LIB_RSA: return "RSA";
    case ERR_LIB_EC: return "EC";
    case ERR_LIB_BIO: return "BIO";
    case ERR_LIB_BN: return "BN";
    case ERR_LIB_CONF: return "CONF";
    case ERR_LIB_CRYPTO: return "CRYPTO";
    case ERR_LIB_DH: return "DH";
    case ERR_LIB_PKCS12: return "PKCS12";
    case ERR_LIB_PKCS7: return "PKCS7";
    case ERR_LIB_PROV: return "PROV";
    case ERR_LIB_OSSL_STORE: return "OSSL_STORE";
    case ERR_LIB_OSSL_DECODER: return "OSSL_DECODER";
    default: return nullptr;
    }
}

// fill_and_set_sslerror(): the text of OpenSSL's error, "[SSL: REASON] text"
void library_error(Outcome& o, std::int64_t code, unsigned long e, const Connection* c, const char* plain = nullptr)
{
    const char* const lib = e != 0 ? library_name(ERR_GET_LIB(e)) : nullptr;
    const char* const why = e != 0 ? ERR_reason_error_string(e) : nullptr;
    // (a reason of another library's failure, "PEM lib", has no name)
    const std::string reason = why != nullptr && (static_cast<unsigned long>(ERR_GET_REASON(e)) & ERR_RFLAG_COMMON) == 0 ? mnemonic(why) : std::string();
    std::string text = plain != nullptr ? plain : why != nullptr ? why : "unknown error";
    std::string verify;
    long verify_code = 0;
    if (c != nullptr && e != 0 && ERR_GET_LIB(e) == ERR_LIB_SSL && ERR_GET_REASON(e) == SSL_R_CERTIFICATE_VERIFY_FAILED) {
        verify_code = SSL_get_verify_result(c->ssl);
        if (verify_code == X509_V_ERR_HOSTNAME_MISMATCH)
            verify = "Hostname mismatch, certificate is not valid for '" + c->hostname + "'.";
        else if (verify_code == X509_V_ERR_IP_ADDRESS_MISMATCH)
            verify = "IP address mismatch, certificate is not valid for '" + c->hostname + "'.";
        else
            verify = X509_verify_cert_error_string(verify_code);
        text += ": " + verify;
    }
    std::string message;
    if (lib != nullptr && !reason.empty())
        message = std::string("[") + lib + ": " + reason + "] " + text;
    else if (lib != nullptr)
        message = std::string("[") + lib + "] " + text;
    else
        message = text;
    o.fail(code, std::move(message));
    put(o.data, lib != nullptr ? lib : "");
    put(o.data, reason);
    put(o.data, verify);
    put(o.data, static_cast<std::int64_t>(verify_code));
}

// _setSSLError(): the error of a call that is of no connection
void last_failure(Outcome& o)
{
    const unsigned long e = ERR_peek_last_error();
    library_error(o, ERR_GET_REASON(e), e, nullptr);
    ERR_clear_error();
}
void errno_failure(Outcome& o, int e) { o.fail(system_error - e, {}); }

// The errno of a file that OpenSSL could not open, or 0. On Windows its library may have a C runtime of its own, and so an errno of its
// own: there the system's error is the first that it noted.
int file_errno()
{
    if (errno != 0)
        return errno;
#if defined(_WIN32)
    if (const unsigned long e = ERR_peek_error(); ERR_GET_LIB(e) == ERR_LIB_SYS)
        switch (ERR_GET_REASON(e)) {
        case ERROR_FILE_NOT_FOUND:
        case ERROR_PATH_NOT_FOUND: return ENOENT;
        case ERROR_ACCESS_DENIED:
        case ERROR_SHARING_VIOLATION: return EACCES;
        default: break;
        }
#endif
    return 0;
}

// PySSL_SetError(): what a call that gave `ret` failed with. `error`, `last` and `saved` were taken with the lock held.
void connection_failure(Outcome& o, const Connection& c, int ret, int error, unsigned long e, int saved)
{
    switch (error) {
    case SSL_ERROR_ZERO_RETURN: o.fail(SSL_ERROR_ZERO_RETURN, "TLS/SSL connection has been closed (EOF)"); break;
    case SSL_ERROR_WANT_READ: o.fail(SSL_ERROR_WANT_READ, "The operation did not complete (read)"); break;
    case SSL_ERROR_WANT_WRITE: o.fail(SSL_ERROR_WANT_WRITE, "The operation did not complete (write)"); break;
    case SSL_ERROR_WANT_X509_LOOKUP: o.fail(SSL_ERROR_WANT_X509_LOOKUP, "The operation did not complete (X509 lookup)"); break;
    case SSL_ERROR_WANT_CONNECT: o.fail(SSL_ERROR_WANT_CONNECT, "The operation did not complete (connect)"); break;
    case SSL_ERROR_SYSCALL:
        if (e != 0)
            library_error(o, SSL_ERROR_SYSCALL, e, &c);
        else if (ret == 0 || saved == 0)
            o.fail(eof_error, "EOF occurred in violation of protocol");
        else
            errno_failure(o, saved);
        break;
    case SSL_ERROR_SSL:
        if (ERR_GET_LIB(e) == ERR_LIB_SSL && ERR_GET_REASON(e) == SSL_R_UNEXPECTED_EOF_WHILE_READING)
            library_error(o, eof_error, e, &c, "EOF occurred in violation of protocol");
        else
            library_error(o, SSL_ERROR_SSL, e, &c, e == 0 ? "A failure in the SSL library occurred" : nullptr);
        break;
    default: o.fail(error, "Invalid error code");
    }
}

// f(ssl) as often as it asks for more of the socket's bytes: its result, above 0. `doing`: "handshake", "read operation", "write operation".
// 0 with no failure: the other side has ended the connection. The thread is in a wait.
template <class F>
int run(Outcome& o, Connection& c, double timeout, const char* doing, bool reading, F&& f)
{
    const socket::Until until(timeout);
    while (true) {
        int ret, error, saved;
        unsigned long e = 0;
        bool ended = false;
        {
            const std::lock_guard<os::mutex> hold(c.lock);
            ERR_clear_error();
            errno = 0;
            ret = f(c.ssl);
#if defined(_WIN32)
            saved = WSAGetLastError();
#else
            saved = errno;
#endif
            error = ret > 0 ? SSL_ERROR_NONE : SSL_get_error(c.ssl, ret);
            if (ret <= 0) {
                e = ERR_peek_last_error();
                ended = error == SSL_ERROR_ZERO_RETURN && SSL_get_shutdown(c.ssl) == SSL_RECEIVED_SHUTDOWN;
            }
        }
        if (ret > 0)
            return ret;
        if (reading && ended)
            return 0;
        if ((error != SSL_ERROR_WANT_READ && error != SSL_ERROR_WANT_WRITE) || !until.waits()) {
            connection_failure(o, c, ret, error, e, saved);
            ERR_clear_error();
            return ret;
        }
        const std::int64_t ready = socket::wait_ready(c.fd, error == SSL_ERROR_WANT_WRITE, false, until);
        if (ready == 0) {
            o.fail(timed_out, std::string("The ") + doing + " timed out");
            return -1;
        }
        if (ready < 0) {
            if (ready == socket::failed(socket::interrupted))
                o.fail(interrupted, {});
            else
                errno_failure(o, static_cast<int>(-ready));
            return -1;
        }
    }
}

// f(the connection) in a call that may be long
template <class F>
bool with_connection(const Any& a, F&& f)
{
    Resource* const r = native::resource_of(a, &release_connection);
    if (r == nullptr)
        return false;
    const shadow::Kept<Resource*> kept(r);
    const threading::Blocked waiting;
    f(*static_cast<Connection*>(r->p));
    return true;
}

int choose_alpn(SSL*, const unsigned char** out, unsigned char* n, const unsigned char* theirs, unsigned int size, void* arg)
{
    const auto* const c = static_cast<const Context*>(arg);
    const int r = SSL_select_next_proto(const_cast<unsigned char**>(out), n, reinterpret_cast<const unsigned char*>(c->alpn.data()),
                                        static_cast<unsigned int>(c->alpn.size()), theirs, size);
    return r == OPENSSL_NPN_NEGOTIATED ? SSL_TLSEXT_ERR_OK : SSL_TLSEXT_ERR_NOACK;
}

int context_index()
{
    static const int i = SSL_CTX_get_ex_new_index(0, nullptr, nullptr, nullptr, nullptr);
    return i;
}
void log_key(const SSL* ssl, const char* line)
{
    auto* const c = static_cast<Context*>(SSL_CTX_get_ex_data(SSL_get_SSL_CTX(ssl), context_index()));
    if (c == nullptr || c->keylog == nullptr)
        return;
    const std::lock_guard<os::mutex> hold(c->keylog_lock);
    (void)BIO_printf(c->keylog, "%s\n", line);
    (void)BIO_flush(c->keylog);
}

struct Password {
    std::string text;
    bool given = false;
    bool too_long = false;
};
int give_password(char* to, int size, int, void* arg)
{
    auto* const p = static_cast<Password*>(arg);
    if (!p->given)
        return -1;
    if (p->text.size() > static_cast<std::size_t>(size)) {
        p->too_long = true;
        return -1;
    }
    std::memcpy(to, p->text.data(), p->text.size());
    return static_cast<int>(p->text.size());
}

// -- a certificate in words: a count before each list

std::string object_name(const ASN1_OBJECT* o, bool number)
{
    char text[256];
    const int n = OBJ_obj2txt(text, sizeof text, o, number ? 1 : 0);
    return std::string(text, static_cast<std::size_t>(std::clamp(n, 0, static_cast<int>(sizeof text) - 1)));
}
std::string utf8_of(const ASN1_STRING* s)
{
    unsigned char* at = nullptr;
    const int n = ASN1_STRING_to_UTF8(&at, s);
    if (n < 0)
        return {};
    std::string text(reinterpret_cast<const char*>(at), static_cast<std::size_t>(n));
    OPENSSL_free(at);
    return text;
}
std::string taken(BIO* b)
{
    char* at = nullptr;
    const long n = BIO_get_mem_data(b, &at);
    std::string text(at != nullptr ? at : "", at != nullptr && n > 0 ? static_cast<std::size_t>(n) : 0);
    (void)BIO_reset(b);
    return text;
}
// _create_tuple_for_X509_NAME(): the sets of names, each a list of pairs
void put_name(std::string& to, const X509_NAME* name)
{
    std::string sets, pairs;
    std::int64_t count = 0, in_set = 0;
    int level = -1;
    const auto end = [&] {
        if (in_set > 0) {
            put(sets, in_set);
            sets += pairs;
            pairs.clear();
            in_set = 0;
            ++count;
        }
    };
    for (int i = 0; i < X509_NAME_entry_count(name); ++i) {
        const X509_NAME_ENTRY* const e = X509_NAME_get_entry(name, i);
        if (X509_NAME_ENTRY_set(e) != level)
            end();
        level = X509_NAME_ENTRY_set(e);
        put(pairs, object_name(X509_NAME_ENTRY_get_object(e), false));
        put(pairs, utf8_of(X509_NAME_ENTRY_get_data(e)));
        ++in_set;
    }
    end();
    put(to, count);
    to += sets;
}
void put_alternatives(std::string& to, X509* x, BIO* b)
{
    auto* const names = static_cast<GENERAL_NAMES*>(X509_get_ext_d2i(x, NID_subject_alt_name, nullptr, nullptr));
    std::string all;
    std::int64_t count = 0;
    const int n = names == nullptr ? 0 : sk_GENERAL_NAME_num(names);
    for (int i = 0; i < n; ++i) {
        const GENERAL_NAME* const g = sk_GENERAL_NAME_value(names, i);
        const auto text = [](const ASN1_IA5STRING* s) { return std::string(reinterpret_cast<const char*>(ASN1_STRING_get0_data(s)), static_cast<std::size_t>(ASN1_STRING_length(s))); };
        if (g->type == GEN_DIRNAME) {
            put(all, "DirName");
            put_name(all, g->d.dirn);
        }
        else if (g->type == GEN_EMAIL || g->type == GEN_DNS || g->type == GEN_URI) {
            put(all, g->type == GEN_EMAIL ? "email" : g->type == GEN_DNS ? "DNS" : "URI");
            put(all, text(g->d.ia5));
        }
        else if (g->type == GEN_RID) {
            put(all, "Registered ID");
            put(all, object_name(g->d.rid, false));
        }
        else if (g->type == GEN_IPADD) {
            const unsigned char* const p = ASN1_STRING_get0_data(g->d.ip);
            const int size = ASN1_STRING_length(g->d.ip);
            char shown[64] = "<invalid>";
            if (size == 4)
                (void)std::snprintf(shown, sizeof shown, "%d.%d.%d.%d", p[0], p[1], p[2], p[3]);
            else if (size == 16) {
                std::string six;
                for (int k = 0; k < 16; k += 2) {
                    (void)std::snprintf(shown, sizeof shown, k == 0 ? "%X" : ":%X", (p[k] << 8) | p[k + 1]);
                    six += shown;
                }
                (void)std::snprintf(shown, sizeof shown, "%s", six.c_str());
            }
            put(all, "IP Address");
            put(all, std::string_view(shown));
        }
        else {
            (void)GENERAL_NAME_print(b, const_cast<GENERAL_NAME*>(g));
            const std::string shown = taken(b);
            const std::size_t at = shown.find(':');
            if (at == std::string::npos)
                continue;
            put(all, std::string_view(shown).substr(0, at));
            put(all, std::string_view(shown).substr(at + 1));
        }
        ++count;
    }
    GENERAL_NAMES_free(names);
    put(to, count);
    to += all;
}
void put_access(std::string& to, X509* x, int method)
{
    auto* const info = static_cast<AUTHORITY_INFO_ACCESS*>(X509_get_ext_d2i(x, NID_info_access, nullptr, nullptr));
    std::string all;
    std::int64_t count = 0;
    for (int i = 0; info != nullptr && i < sk_ACCESS_DESCRIPTION_num(info); ++i) {
        const ACCESS_DESCRIPTION* const d = sk_ACCESS_DESCRIPTION_value(info, i);
        if (OBJ_obj2nid(d->method) != method || d->location->type != GEN_URI)
            continue;
        const ASN1_IA5STRING* const uri = d->location->d.uniformResourceIdentifier;
        put(all, std::string_view(reinterpret_cast<const char*>(ASN1_STRING_get0_data(uri)), static_cast<std::size_t>(ASN1_STRING_length(uri))));
        ++count;
    }
    AUTHORITY_INFO_ACCESS_free(info);
    put(to, count);
    to += all;
}
void put_lists(std::string& to, X509* x)
{
    auto* const points = static_cast<CRL_DIST_POINTS*>(X509_get_ext_d2i(x, NID_crl_distribution_points, nullptr, nullptr));
    std::string all;
    std::int64_t count = 0;
    for (int i = 0; points != nullptr && i < sk_DIST_POINT_num(points); ++i) {
        const DIST_POINT* const p = sk_DIST_POINT_value(points, i);
        if (p->distpoint == nullptr || p->distpoint->type != 0)
            continue;
        const GENERAL_NAMES* const names = p->distpoint->name.fullname;
        for (int k = 0; k < sk_GENERAL_NAME_num(names); ++k) {
            const GENERAL_NAME* const g = sk_GENERAL_NAME_value(names, k);
            if (g->type != GEN_URI)
                continue;
            const ASN1_IA5STRING* const uri = g->d.uniformResourceIdentifier;
            put(all, std::string_view(reinterpret_cast<const char*>(ASN1_STRING_get0_data(uri)), static_cast<std::size_t>(ASN1_STRING_length(uri))));
            ++count;
        }
    }
    CRL_DIST_POINTS_free(points);
    put(to, count);
    to += all;
}
// _decode_certificate(): the subject, the issuer, the version, the serial number, the two times, the other names, and the three lists of URIs
std::string in_words(X509* x)
{
    std::string to;
    BIO* const b = BIO_new(BIO_s_mem());
    put_name(to, X509_get_subject_name(x));
    put_name(to, X509_get_issuer_name(x));
    put(to, static_cast<std::int64_t>(X509_get_version(x) + 1));
    (void)i2a_ASN1_INTEGER(b, X509_get0_serialNumber(x));
    put(to, taken(b));
    (void)ASN1_TIME_print(b, X509_get0_notBefore(x));
    put(to, taken(b));
    (void)ASN1_TIME_print(b, X509_get0_notAfter(x));
    put(to, taken(b));
    put_alternatives(to, x, b);
    put_access(to, x, NID_ad_OCSP);
    put_access(to, x, NID_ad_ca_issuers);
    put_lists(to, x);
    BIO_free(b);
    ERR_clear_error();
    return to;
}
std::string encoded(X509* x)
{
    unsigned char* at = nullptr;
    const int n = i2d_X509(x, &at);
    if (n < 0)
        return {};
    std::string text(reinterpret_cast<const char*>(at), static_cast<std::size_t>(n));
    OPENSSL_free(at);
    return text;
}

}  // namespace

// -- a context --------------------------------------------------------------------------------

// protocol: CPython's numbers: 2 any version, 16 a client's, 17 a server's, 3 to 5 one version alone
Any new_context(Int protocol)
{
    const int p = c_int(protocol);
    Outcome o;
    SSL_CTX* const ctx = SSL_CTX_new(p == 16 ? TLS_client_method() : p == 17 ? TLS_server_method() : TLS_method());
    if (ctx == nullptr) {
        last_failure(o);
        return reply(o);
    }
    SSL_CTX_set_verify(ctx, p == 16 ? SSL_VERIFY_PEER | SSL_VERIFY_FAIL_IF_NO_PEER_CERT : SSL_VERIFY_NONE, nullptr);
    (void)SSL_CTX_set_options(ctx, (SSL_OP_ALL & ~SSL_OP_DONT_INSERT_EMPTY_FRAGMENTS) | SSL_OP_NO_SSLv3 | SSL_OP_NO_COMPRESSION | SSL_OP_CIPHER_SERVER_PREFERENCE
                                       | SSL_OP_SINGLE_DH_USE | SSL_OP_SINGLE_ECDH_USE | SSL_OP_ENABLE_MIDDLEBOX_COMPAT);
    int good = SSL_CTX_set_cipher_list(ctx, "@SECLEVEL=2:ECDH+AESGCM:ECDH+CHACHA20:ECDH+AES:DHE+AES:!aNULL:!eNULL:!aDSS:!SHA1:!AESCCM");
    const int only = p == 3 ? TLS1_VERSION : p == 4 ? TLS1_1_VERSION : p == 5 ? TLS1_2_VERSION : 0;
    good = good != 0 && SSL_CTX_set_min_proto_version(ctx, only != 0 ? only : TLS1_2_VERSION) != 0 && (only == 0 || SSL_CTX_set_max_proto_version(ctx, only) != 0);
    if (good == 0) {
        last_failure(o);
        SSL_CTX_free(ctx);
        return reply(o);
    }
    (void)SSL_CTX_set_mode(ctx, SSL_MODE_RELEASE_BUFFERS);
    constexpr unsigned char name[] = "Python";
    (void)SSL_CTX_set_session_id_context(ctx, name, sizeof name);
    X509_VERIFY_PARAM* const params = SSL_CTX_get0_param(ctx);
    (void)X509_VERIFY_PARAM_set_flags(params, X509_V_FLAG_TRUSTED_FIRST);
    X509_VERIFY_PARAM_set_hostflags(params, X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS);
    SSL_CTX_set_post_handshake_auth(ctx, 0);
    auto made = std::make_shared<Context>();
    made->ctx = ctx;
    made->protocol = p;
    (void)SSL_CTX_set_ex_data(ctx, context_index(), made.get());
    return reply(o, {}, 0, new Held(std::move(made)), &release_context, 4096);
}

// A setting of the context's: 0 its options, 1 and 2 the lowest and the highest version, 3 the mode of verifying, 4 its flags, 5 the host's
// flags, 6 the security level, 7 a server's tickets, 8 whether certificates may be asked for after the handshake
Int setting(const Any& context, Int which)
{
    Context* const c = context_of(context);
    if (c == nullptr)
        return Int{};
    std::int64_t v = 0;
    switch (c_int(which)) {
    case 0: v = static_cast<std::int64_t>(SSL_CTX_get_options(c->ctx)); break;
    case 1: v = SSL_CTX_get_min_proto_version(c->ctx); break;
    case 2: v = SSL_CTX_get_max_proto_version(c->ctx); break;
    case 3: v = SSL_CTX_get_verify_mode(c->ctx); break;
    case 4: v = static_cast<std::int64_t>(X509_VERIFY_PARAM_get_flags(SSL_CTX_get0_param(c->ctx))); break;
    case 5: v = X509_VERIFY_PARAM_get_hostflags(SSL_CTX_get0_param(c->ctx)); break;
    case 6: v = SSL_CTX_get_security_level(c->ctx); break;
    case 7: v = static_cast<std::int64_t>(SSL_CTX_get_num_tickets(c->ctx)); break;
    default: break;
    }
    return Int(v);
}
bool set(const Any& context, Int which, Int value)
{
    Context* const c = context_of(context);
    if (c == nullptr)
        return false;
    const std::int64_t v = value.value();
    switch (c_int(which)) {
    case 0: {
        const std::uint64_t now = SSL_CTX_get_options(c->ctx), wanted = static_cast<std::uint64_t>(v);
        (void)SSL_CTX_clear_options(c->ctx, now & ~wanted);
        (void)SSL_CTX_set_options(c->ctx, ~now & wanted);
        return true;
    }
    case 1: return SSL_CTX_set_min_proto_version(c->ctx, v) != 0;
    case 2: return SSL_CTX_set_max_proto_version(c->ctx, v) != 0;
    case 3: SSL_CTX_set_verify(c->ctx, static_cast<int>(v), SSL_CTX_get_verify_callback(c->ctx)); return true;
    case 4: {
        X509_VERIFY_PARAM* const p = SSL_CTX_get0_param(c->ctx);
        const unsigned long now = X509_VERIFY_PARAM_get_flags(p), wanted = static_cast<unsigned long>(v);
        return X509_VERIFY_PARAM_clear_flags(p, now & ~wanted) != 0 && X509_VERIFY_PARAM_set_flags(p, ~now & wanted) != 0;
    }
    case 5: X509_VERIFY_PARAM_set_hostflags(SSL_CTX_get0_param(c->ctx), static_cast<unsigned>(v)); return true;
    case 7: return SSL_CTX_set_num_tickets(c->ctx, static_cast<std::size_t>(v)) != 0;
    case 8: SSL_CTX_set_post_handshake_auth(c->ctx, static_cast<int>(v)); return true;
    default: return false;
    }
}

Any set_ciphers(const Any& context, const bytes& list)
{
    Context* const c = context_of(context);
    Outcome o;
    if (c != nullptr && SSL_CTX_set_cipher_list(c->ctx, std::string(list.view()).c_str()) == 0) {
        ERR_clear_error();
        o.fail(plain_error, "No cipher can be selected.");
    }
    return reply(o);
}

namespace {
void put_cipher(std::string& to, const SSL_CIPHER* c)
{
    char text[512] = "";
    int all = 0;
    const int secret = SSL_CIPHER_get_bits(c, &all);
    const auto short_name = [](int nid) { return nid != NID_undef ? OBJ_nid2ln(nid) : ""; };
    put(to, static_cast<std::int64_t>(SSL_CIPHER_get_id(c)));
    put(to, SSL_CIPHER_get_name(c));
    put(to, SSL_CIPHER_get_version(c));
    std::string_view shown = SSL_CIPHER_description(c, text, sizeof text) != nullptr ? text : "";
    put(to, shown.substr(0, shown.find('\n')));
    put(to, static_cast<std::int64_t>(secret));
    put(to, static_cast<std::int64_t>(all));
    put(to, static_cast<std::int64_t>(SSL_CIPHER_is_aead(c)));
    put(to, short_name(SSL_CIPHER_get_cipher_nid(c)));
    put(to, short_name(SSL_CIPHER_get_digest_nid(c)));
    put(to, short_name(SSL_CIPHER_get_kx_nid(c)));
    put(to, short_name(SSL_CIPHER_get_auth_nid(c)));
}
}  // namespace

// Eleven words for each cipher
Any get_ciphers(const Any& context)
{
    Context* const c = context_of(context);
    std::string all;
    if (c != nullptr) {
        SSL* const s = SSL_new(c->ctx);
        const STACK_OF(SSL_CIPHER)* const list = s != nullptr ? SSL_get_ciphers(s) : nullptr;
        for (int i = 0; list != nullptr && i < sk_SSL_CIPHER_num(list); ++i)
            put_cipher(all, sk_SSL_CIPHER_value(list, i));
        SSL_free(s);
    }
    return reply(Outcome{}, all);
}

Any load_cert_chain(const Any& context, const bytes& certificate, const bytes& key, const bytes& password, bool has_password)
{
    Context* const c = context_of(context);
    Outcome o;
    if (c == nullptr)
        return reply(o);
    const std::string file(certificate.view()), key_file(key.view());
    Password secret{std::string(password.view()), has_password, false};
    const shadow::Kept<Any> kept(context);
    {
        const threading::Blocked waiting;
        const auto old_callback = SSL_CTX_get_default_passwd_cb(c->ctx);
        void* const old_data = SSL_CTX_get_default_passwd_cb_userdata(c->ctx);
        if (has_password) {
            SSL_CTX_set_default_passwd_cb(c->ctx, &give_password);
            SSL_CTX_set_default_passwd_cb_userdata(c->ctx, &secret);
        }
        const auto failed = [&] {
            if (secret.too_long) {
                ERR_clear_error();
                o.fail(value_error, "password cannot be longer than 1024 bytes");
            }
            else if (const int e = file_errno(); e != 0) {
                ERR_clear_error();
                errno_failure(o, e);
            }
            else
                last_failure(o);
        };
        ERR_clear_error();
        errno = 0;
        if (SSL_CTX_use_certificate_chain_file(c->ctx, file.c_str()) != 1)
            failed();
        else {
            errno = 0;
            if (SSL_CTX_use_PrivateKey_file(c->ctx, key_file.c_str(), SSL_FILETYPE_PEM) != 1)
                failed();
            else if (SSL_CTX_check_private_key(c->ctx) != 1)
                last_failure(o);
        }
        SSL_CTX_set_default_passwd_cb(c->ctx, old_callback);
        SSL_CTX_set_default_passwd_cb_userdata(c->ctx, old_data);
    }
    return reply(o);
}

// The certificates of a file, a directory (each empty: none)
Any load_verify_locations(const Any& context, const bytes& file, const bytes& directory)
{
    Context* const c = context_of(context);
    Outcome o;
    if (c == nullptr)
        return reply(o);
    const std::string f(file.view()), d(directory.view());
    const shadow::Kept<Any> kept(context);
    {
        const threading::Blocked waiting;
        ERR_clear_error();
        errno = 0;
        if (SSL_CTX_load_verify_locations(c->ctx, f.empty() ? nullptr : f.c_str(), d.empty() ? nullptr : d.c_str()) != 1) {
            if (const int e = file_errno(); e != 0)
                errno_failure(o, e);
            else
                last_failure(o);
        }
        ERR_clear_error();
    }
    return reply(o);
}

// _add_ca_certs(): the certificates of a text (PEM) or of bytes (DER)
Any add_certificates(const Any& context, const bytes& data, bool pem)
{
    Context* const c = context_of(context);
    Outcome o;
    if (c == nullptr)
        return reply(o);
    const std::string_view v = data.view();
    BIO* const b = BIO_new_mem_buf(v.data(), static_cast<int>(v.size()));
    X509_STORE* const store = SSL_CTX_get_cert_store(c->ctx);
    int loaded = 0;
    bool good = true;
    while (good) {
        if (!pem && loaded > 0 && BIO_eof(b))   // (the end: OpenSSL 3 and 4 have another error for a certificate read there)
            break;
        X509* const x = pem ? PEM_read_bio_X509(b, nullptr, nullptr, nullptr) : d2i_X509_bio(b, nullptr);
        if (x == nullptr)
            break;
        const int r = X509_STORE_add_cert(store, x);
        X509_free(x);
        if (r == 0) {
            const unsigned long e = ERR_peek_last_error();
            good = ERR_GET_LIB(e) == ERR_LIB_X509 && ERR_GET_REASON(e) == X509_R_CERT_ALREADY_IN_HASH_TABLE;
            if (good)
                ERR_clear_error();
        }
        ++loaded;
    }
    const unsigned long e = ERR_peek_last_error();
    if (loaded == 0)
        o.fail(0, pem ? "no start line: cadata does not contain a certificate" : "not enough data: cadata does not contain a certificate");
    else if (!pem && ERR_GET_LIB(e) == ERR_LIB_ASN1 && ERR_GET_REASON(e) == ASN1_R_HEADER_TOO_LONG) {}
    else if (pem && ERR_GET_LIB(e) == ERR_LIB_PEM && ERR_GET_REASON(e) == PEM_R_NO_START_LINE) {}
    else if (e != 0)
        last_failure(o);
    ERR_clear_error();
    BIO_free(b);
    return reply(o);
}

Any set_default_verify_paths(const Any& context)
{
    Context* const c = context_of(context);
    Outcome o;
    if (c != nullptr && SSL_CTX_set_default_verify_paths(c->ctx) == 0)
        last_failure(o);
    ERR_clear_error();
    return reply(o);
}
Any default_verify_paths()
{
    std::string all;
    put(all, X509_get_default_cert_file_env());
    put(all, X509_get_default_cert_file());
    put(all, X509_get_default_cert_dir_env());
    put(all, X509_get_default_cert_dir());
    return reply(Outcome{}, all);
}

// The context's certificates: how many, how many of them are authorities', how many lists of revoked ones; each authority's (which: -1), and
// each in words or as it is
Any store(const Any& context, bool words, bool numbers)
{
    Context* const c = context_of(context);
    std::string all, each;
    std::int64_t certificates = 0, authorities = 0, lists = 0;
    if (c != nullptr) {
        X509_STORE* const s = SSL_CTX_get_cert_store(c->ctx);
        (void)X509_STORE_lock(s);
        const STACK_OF(X509_OBJECT)* const objects = X509_STORE_get0_objects(s);
        for (int i = 0; i < sk_X509_OBJECT_num(objects); ++i) {
            const X509_OBJECT* const x = sk_X509_OBJECT_value(objects, i);
            if (X509_OBJECT_get_type(x) == X509_LU_CRL)
                ++lists;
            else if (X509_OBJECT_get_type(x) == X509_LU_X509) {
                ++certificates;
                X509* const one = X509_OBJECT_get0_X509(x);
                if (X509_check_ca(one) == 0)
                    continue;
                ++authorities;
                if (!numbers)
                    put(each, words ? in_words(one) : encoded(one));
            }
        }
        (void)X509_STORE_unlock(s);
        if (numbers) {
            put(all, certificates);
            put(all, lists);
            put(all, authorities);
        }
    }
    return reply(Outcome{}, numbers ? all : each);
}

bool set_alpn(const Any& context, const bytes& protocols)
{
    Context* const c = context_of(context);
    if (c == nullptr)
        return false;
    c->alpn = std::string(protocols.view());
    if (SSL_CTX_set_alpn_protos(c->ctx, reinterpret_cast<const unsigned char*>(c->alpn.data()), static_cast<unsigned>(c->alpn.size())) != 0)
        return false;
    SSL_CTX_set_alpn_select_cb(c->ctx, &choose_alpn, c);
    return true;
}

Any set_curve(const Any& context, const bytes& name)
{
    Context* const c = context_of(context);
    Outcome o;
    const std::string n(name.view());
    if (c != nullptr && OBJ_sn2nid(n.c_str()) == NID_undef)
        o.fail(value_error, "unknown elliptic curve name " + n);
    else if (c != nullptr && SSL_CTX_set1_groups_list(c->ctx, n.c_str()) == 0)
        last_failure(o);
    return reply(o);
}

// An empty name: no file
Any set_keylog(const Any& context, const bytes& name)
{
    Context* const c = context_of(context);
    Outcome o;
    if (c == nullptr)
        return reply(o);
    const std::lock_guard<os::mutex> hold(c->keylog_lock);
    SSL_CTX_set_keylog_callback(c->ctx, nullptr);
    BIO_free_all(c->keylog);
    c->keylog = nullptr;
    if (!name.view().empty()) {
        errno = 0;
        c->keylog = BIO_new_file(std::string(name.view()).c_str(), "a");
        if (c->keylog == nullptr) {
            errno_failure(o, file_errno());
            ERR_clear_error();
        }
        else {
            if (BIO_tell(c->keylog) == 0)
                (void)BIO_puts(c->keylog, "# TLS secrets log file, generated by OpenSSL / Python\n");
            (void)BIO_flush(c->keylog);
            SSL_CTX_set_keylog_callback(c->ctx, &log_key);
        }
    }
    return reply(o);
}

// -- a connection -------------------------------------------------------------------------------

// newPySSLSocket(). An empty hostname: none
Any wrap(const Any& context, Int fd, bool server, const bytes& hostname, bool check, bool later)
{
    Context* const c = context_of(context);
    Outcome o;
    if (c == nullptr)
        return reply(o);
    ERR_clear_error();
    auto* const made = new Connection;
    made->context = *static_cast<Held*>(native::resource_of(context, &release_context)->p);
    made->fd = static_cast<socket::Handle>(fd.value());
    made->hostname = std::string(hostname.view());
    made->ssl = SSL_new(c->ctx);
    SSL* const s = made->ssl;
    bool good = s != nullptr && SSL_set_fd(s, static_cast<int>(made->fd)) != 0;
    if (good) {
        (void)SSL_set_mode(s, SSL_MODE_ENABLE_PARTIAL_WRITE | SSL_MODE_ACCEPT_MOVING_WRITE_BUFFER | SSL_MODE_AUTO_RETRY);
        if (later && server && (SSL_get_verify_mode(s) & SSL_VERIFY_PEER) != 0)   // (certificates asked for after the handshake)
            SSL_set_verify(s, SSL_get_verify_mode(s) | SSL_VERIFY_POST_HANDSHAKE, nullptr);
        SSL_set_post_handshake_auth(s, later ? 1 : 0);
        if (!made->hostname.empty()) {
            ASN1_OCTET_STRING* const address = a2i_IPADDRESS(made->hostname.c_str());
            ERR_clear_error();
            made->address = address != nullptr;
            if (address == nullptr)
                good = SSL_set_tlsext_host_name(s, made->hostname.c_str()) != 0;
            if (good && check)
                good = address == nullptr ? SSL_set1_host(s, made->hostname.c_str()) != 0
                                          : X509_VERIFY_PARAM_set1_ip(SSL_get0_param(s), ASN1_STRING_get0_data(address), static_cast<std::size_t>(ASN1_STRING_length(address))) != 0;
            ASN1_OCTET_STRING_free(address);
        }
    }
    if (!good) {
        last_failure(o);
        delete made;
        return reply(o);
    }
    if (server)
        SSL_set_accept_state(s);
    else
        SSL_set_connect_state(s);
    return reply(o, {}, 0, made, &release_connection, 32768);
}

Any handshake(const Any& connection, double timeout)
{
    Outcome o;
    if (!with_connection(connection, [&](Connection& c) { (void)run(o, c, timeout, "handshake operation", false, [](SSL* s) { return SSL_do_handshake(s); }); }))
        return Any();
    return reply(o);
}

Any read(const Any& connection, Int size, double timeout)
{
    Outcome o;
    const auto n = static_cast<std::size_t>(std::clamp<std::int64_t>(size.value(), 0, 1 << 24));
    const std::unique_ptr<char[]> room(new char[n + 1]);
    int got = 0;
    if (!with_connection(connection, [&](Connection& c) {
            if (n > 0)
                got = run(o, c, timeout, "read operation", true, [&](SSL* s) { return SSL_read(s, room.get(), static_cast<int>(n)); });
        }))
        return Any();
    return reply(o, std::string_view(room.get(), got > 0 ? static_cast<std::size_t>(got) : 0));
}

// data[at:]: how much of it was taken
Any write(const Any& connection, const bytes& data, Int at, double timeout)
{
    Outcome o;
    int sent = 0;
    const std::string_view rest = data.view().substr(static_cast<std::size_t>(at.value()));
    const shadow::Kept<bytes> kept(data);
    if (!rest.empty() && !with_connection(connection, [&](Connection& c) {
            sent = run(o, c, timeout, "write operation", false,
                       [&](SSL* s) { return SSL_write(s, rest.data(), static_cast<int>(std::min<std::size_t>(rest.size(), INT_MAX))); });
        }))
        return Any();
    return reply(o, {}, sent);
}

// _ssl__SSLSocket_shutdown_impl()
Any shut(const Any& connection, double timeout)
{
    Outcome o;
    if (!with_connection(connection, [&](Connection& c) {
            const socket::Until until(timeout);
            int zeros = 0;
            while (true) {
                int ret, error, saved;
                unsigned long e;
                {
                    const std::lock_guard<os::mutex> hold(c.lock);
                    if (c.seen_zero)   // (OpenSSL would take what follows the other side's end for more of TLS)
                        SSL_set_read_ahead(c.ssl, 0);
                    ERR_clear_error();
                    errno = 0;
                    ret = SSL_shutdown(c.ssl);
                    saved = errno;
                    error = ret > 0 ? SSL_ERROR_NONE : SSL_get_error(c.ssl, ret);
                    e = ERR_peek_last_error();
                }
                if (ret > 0)
                    return;
                if (ret == 0) {
                    if (++zeros > 1)   // (the other side has not answered: no more to wait for)
                        return;
                    c.seen_zero = true;
                    continue;
                }
                if ((error != SSL_ERROR_WANT_READ && error != SSL_ERROR_WANT_WRITE) || !until.waits()) {
                    connection_failure(o, c, ret, error, e, saved);
                    ERR_clear_error();
                    return;
                }
                const std::int64_t ready = socket::wait_ready(c.fd, error == SSL_ERROR_WANT_WRITE, false, until);
                if (ready == 0) {
                    o.fail(timed_out, error == SSL_ERROR_WANT_READ ? "The read operation timed out" : "The write operation timed out");
                    return;
                }
                if (ready < 0) {
                    if (ready == socket::failed(socket::interrupted))
                        o.fail(interrupted, {});
                    else
                        errno_failure(o, static_cast<int>(-ready));
                    return;
                }
            }
        }))
        return Any();
    return reply(o);
}

Int pending(const Any& connection)
{
    int n = 0;
    (void)with_connection(connection, [&](Connection& c) {
        const std::lock_guard<os::mutex> hold(c.lock);
        n = SSL_pending(c.ssl);
    });
    return Int(static_cast<std::int64_t>(n));
}

// What a connection is: 0 its version, 1 its cipher (the name, the version, the bits), 2 the protocol of ALPN, 3 the compression, 4 the ciphers
// both have (eleven words each); in words
Any about(const Any& connection, Int which)
{
    std::string all;
    if (!with_connection(connection, [&](Connection& c) {
            const std::lock_guard<os::mutex> hold(c.lock);
            switch (c_int(which)) {
            case 0:
                if (SSL_is_init_finished(c.ssl) != 0)
                    put(all, SSL_get_version(c.ssl));
                break;
            case 1:
                if (const SSL_CIPHER* const now = SSL_get_current_cipher(c.ssl)) {
                    put(all, SSL_CIPHER_get_name(now));
                    put(all, SSL_CIPHER_get_version(now));
                    put(all, static_cast<std::int64_t>(SSL_CIPHER_get_bits(now, nullptr)));
                }
                break;
            case 2: {
                const unsigned char* at = nullptr;
                unsigned int n = 0;
                SSL_get0_alpn_selected(c.ssl, &at, &n);
                if (at != nullptr)
                    put(all, std::string_view(reinterpret_cast<const char*>(at), n));
                break;
            }
            case 3:
                if (const COMP_METHOD* const m = SSL_get_current_compression(c.ssl))
                    if (const char* const n = OBJ_nid2sn(COMP_get_type(m)))
                        put(all, n);
                break;
            case 4: {
                const STACK_OF(SSL_CIPHER)* const theirs = SSL_get_client_ciphers(c.ssl);
                const STACK_OF(SSL_CIPHER)* const ours = SSL_get_ciphers(c.ssl);
                for (int i = 0; theirs != nullptr && ours != nullptr && i < sk_SSL_CIPHER_num(theirs); ++i) {
                    const SSL_CIPHER* const x = sk_SSL_CIPHER_value(theirs, i);
                    if (sk_SSL_CIPHER_find(const_cast<STACK_OF(SSL_CIPHER)*>(ours), const_cast<SSL_CIPHER*>(x)) >= 0)
                        put_cipher(all, x);
                }
                break;
            }
            default: break;
            }
        }))
        return Any();
    return reply(Outcome{}, all);
}

// The other side's certificate. value: 0 the handshake is not over, 1 there is none, 2 one that was not verified, 3 one that was
Any peer(const Any& connection, bool words)
{
    std::string all;
    std::int64_t state = 0;
    if (!with_connection(connection, [&](Connection& c) {
            const std::lock_guard<os::mutex> hold(c.lock);
            if (SSL_is_init_finished(c.ssl) == 0)
                return;
            X509* const x = SSL_get1_peer_certificate(c.ssl);
            state = x == nullptr ? 1 : (SSL_get_verify_mode(c.ssl) & SSL_VERIFY_PEER) != 0 ? 3 : 2;
            if (x != nullptr && !(words && state == 2))
                all = words ? in_words(x) : encoded(x);
            X509_free(x);
        }))
        return Any();
    return reply(Outcome{}, all, state);
}
Any chain(const Any& connection, bool verified)
{
    std::string all;
    if (!with_connection(connection, [&](Connection& c) {
            const std::lock_guard<os::mutex> hold(c.lock);
            const STACK_OF(X509)* const list = verified ? SSL_get0_verified_chain(c.ssl) : SSL_get_peer_cert_chain(c.ssl);
            if (!verified && SSL_is_server(c.ssl) != 0)
                if (X509* const own = SSL_get1_peer_certificate(c.ssl)) {
                    put(all, encoded(own));
                    X509_free(own);
                }
            for (int i = 0; list != nullptr && i < sk_X509_num(list); ++i)
                put(all, encoded(sk_X509_value(list, i)));
        }))
        return Any();
    return reply(Outcome{}, all);
}

// tls-unique
Any binding(const Any& connection)
{
    char text[128];
    std::size_t n = 0;
    if (!with_connection(connection, [&](Connection& c) {
            const std::lock_guard<os::mutex> hold(c.lock);
            const bool resumed = SSL_session_reused(c.ssl) != 0;
            n = resumed != (SSL_is_server(c.ssl) == 0) ? SSL_get_finished(c.ssl, text, sizeof text) : SSL_get_peer_finished(c.ssl, text, sizeof text);
        }))
        return Any();
    return reply(Outcome{}, std::string_view(text, n));
}

Any ask_certificate(const Any& connection)
{
    Outcome o;
    if (!with_connection(connection, [&](Connection& c) {
            const std::lock_guard<os::mutex> hold(c.lock);
            if (SSL_verify_client_post_handshake(c.ssl) == 0)
                last_failure(o);
        }))
        return Any();
    return reply(o);
}

// -- sessions

Any session(const Any& connection)
{
    SSL_SESSION* s = nullptr;
    if (!with_connection(connection, [&](Connection& c) {
            const std::lock_guard<os::mutex> hold(c.lock);
            s = SSL_get1_session(c.ssl);
            if (s != nullptr && SSL_SESSION_is_resumable(s) == 0 && SSL_version(c.ssl) != TLS1_3_VERSION) {
                SSL_SESSION_free(s);
                s = nullptr;
            }
        }))
        return Any();
    return reply(Outcome{}, {}, 0, s, &release_session, 1024);
}
Any use_session(const Any& connection, const Any& of)
{
    Resource* const r = native::resource_of(of, &release_session);
    Outcome o;
    if (r == nullptr)
        return Any();
    auto* const s = static_cast<SSL_SESSION*>(r->p);
    const shadow::Kept<Resource*> kept(r);
    if (!with_connection(connection, [&](Connection& c) {
            const std::lock_guard<os::mutex> hold(c.lock);
            SSL_SESSION* const own = SSL_SESSION_dup(s);   // (OpenSSL changes the one that it is given)
            if (own == nullptr || SSL_set_session(c.ssl, own) == 0)
                last_failure(o);
            SSL_SESSION_free(own);
        }))
        return Any();
    return reply(o);
}
bool session_reused(const Any& connection)
{
    bool r = false;
    (void)with_connection(connection, [&](Connection& c) {
        const std::lock_guard<os::mutex> hold(c.lock);
        r = SSL_session_reused(c.ssl) != 0;
    });
    return r;
}
// Its time, its timeout, the hint of its ticket, whether it has one, and its id
Any session_about(const Any& of)
{
    Resource* const r = native::resource_of(of, &release_session);
    if (r == nullptr)
        return Any();
    const auto* const s = static_cast<const SSL_SESSION*>(r->p);
    std::string all;
    put(all, static_cast<std::int64_t>(SSL_SESSION_get_time(s)));
    put(all, static_cast<std::int64_t>(SSL_SESSION_get_timeout(s)));
    put(all, static_cast<std::int64_t>(SSL_SESSION_get_ticket_lifetime_hint(s)));
    put(all, static_cast<std::int64_t>(SSL_SESSION_has_ticket(s)));
    unsigned int n = 0;
    const unsigned char* const id = SSL_SESSION_get_id(s, &n);
    put(all, std::string_view(reinterpret_cast<const char*>(id), n));
    return reply(Outcome{}, all);
}

// -- the library ----------------------------------------------------------------------------------

str version() { return str(std::string_view(OpenSSL_version(OPENSSL_VERSION))); }
Int version_number() { return Int(static_cast<std::int64_t>(OpenSSL_version_num())); }

Any random(Int size)
{
    Outcome o;
    std::string data(static_cast<std::size_t>(size.value()), '\0');
    if (RAND_bytes(reinterpret_cast<unsigned char*>(data.data()), static_cast<int>(data.size())) != 1)
        last_failure(o);
    return reply(o, data);
}
bool random_ready() { return RAND_status() == 1; }
void add_random(const bytes& data, double entropy)
{
    const std::string_view v = data.view();
    RAND_add(v.data(), static_cast<int>(std::min<std::size_t>(v.size(), INT_MAX)), entropy);
}

// A certificate of a file, in words
Any decode_file(const bytes& name)
{
    Outcome o;
    std::string all;
    errno = 0;
    BIO* const b = BIO_new_file(std::string(name.view()).c_str(), "r");
    X509* const x = b != nullptr ? PEM_read_bio_X509(b, nullptr, nullptr, nullptr) : nullptr;
    if (x == nullptr) {
        ERR_clear_error();
        o.fail(1, b == nullptr ? "Can't open file" : "Error decoding PEM-encoded file");
    }
    else
        all = in_words(x);
    X509_free(x);
    BIO_free(b);
    return reply(o, all);
}

// Windows' certificates of the store `name`: for each its encoding, whether it is trusted for all, the uses it is trusted for, and itself
Any system_certificates([[maybe_unused]] const bytes& name)
{
    std::string all;
#if defined(_WIN32)
    const HCERTSTORE s = CertOpenStore(CERT_STORE_PROV_SYSTEM_A, 0, 0,
                                       CERT_STORE_READONLY_FLAG | CERT_STORE_OPEN_EXISTING_FLAG | CERT_SYSTEM_STORE_CURRENT_USER, std::string(name.view()).c_str());
    for (PCCERT_CONTEXT x = nullptr; s != nullptr && (x = CertEnumCertificatesInStore(s, x)) != nullptr;) {
        if ((x->dwCertEncodingType & X509_ASN_ENCODING) == 0)
            continue;
        DWORD size = 0;
        std::string uses;
        bool every = CertGetEnhancedKeyUsage(x, 0, nullptr, &size) == 0 && GetLastError() == static_cast<DWORD>(CRYPT_E_NOT_FOUND);
        if (!every && size != 0) {
            const std::unique_ptr<char[]> room(new char[size]);
            auto* const usage = reinterpret_cast<CERT_ENHKEY_USAGE*>(room.get());
            if (CertGetEnhancedKeyUsage(x, 0, usage, &size) != 0) {
                every = usage->cUsageIdentifier == 0 && GetLastError() == static_cast<DWORD>(CRYPT_E_NOT_FOUND);
                for (DWORD i = 0; i < usage->cUsageIdentifier; ++i)
                    uses.append(usage->rgpszUsageIdentifier[i]).push_back(' ');
            }
        }
        put(all, static_cast<std::int64_t>(every ? 1 : 0));
        put(all, uses);
        put(all, std::string_view(reinterpret_cast<const char*>(x->pbCertEncoded), x->cbCertEncoded));
    }
    if (s != nullptr)
        (void)CertCloseStore(s, 0);
#endif
    return reply(Outcome{}, all);
}

#if defined(SNAKEHEAD_NATIVE_INSIDE)
// the library is in the program (a static library): so is its licence
namespace {
const bool noted = (add_third_party_notices(
#include "ssl_notice.inc"
                        ),
                    true);
}
#endif

}  // namespace snakehead::ssl
