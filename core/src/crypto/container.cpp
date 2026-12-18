// Password-protected container for the book export file. Format and threat model: docs/export-container.md.
//
//   header (68 bytes, authenticated as associated data of the first chunk)
//     0  "CHOBOENC"            8  magic
//     8  version = 1           1
//     9  kdf = 1 (Argon2id)    1
//    10  flags = 0             2
//    12  m_kib                 4  little endian
//    16  t (passes)            4
//    20  p (lanes)             4
//    24  salt                 16  OS CSPRNG
//    40  nonce                24  OS CSPRNG
//    64  chunk (plain bytes)   4
//   then chunks: ciphertext (chunk bytes; the last one fewer, possibly 0) + 16-byte Poly1305 tag.
//   Monocypher's crypto_aead_write/read (XChaCha20-Poly1305, a new key per chunk from the running state)
//   orders the chunks; the associated data of each chunk ends with a final-flag byte (1 only on the last
//   chunk), so a reordered, dropped, appended or truncated chunk fails authentication.
#include "crypto/container.h"

#include <cstdio>
#include <cstring>
#include <filesystem>
#include <memory>
#include <vector>

#include "chobo.h"
#include "monocypher.h"
#include "unicode/ucd.h"

#if defined(_WIN32)
#  include <windows.h>
#  include <bcrypt.h>
#elif defined(__APPLE__)
#  include <stdlib.h>  // arc4random_buf
#else
#  include <cerrno>
#  include <sys/random.h>  // getrandom (glibc 2.25+, Android API 28+)
#endif

namespace chobo::container {
namespace {

constexpr char kMagic[8] = {'C', 'H', 'O', 'B', 'O', 'E', 'N', 'C'};
constexpr uint8_t kVersion = 1, kKdfArgon2id = 1;
constexpr size_t kMac = 16;
// accepted on decrypt (and on encrypt when a test passes its own parameters)
constexpr uint32_t kMaxMKib = 262144, kMaxT = 64, kMaxP = 8, kMinChunk = 1024, kMaxChunk = 1u << 20;
const char* const kWrong = "wrong password or damaged file";

[[noreturn]] void fail(int status, const char* code, const std::string& msg) { throw Error(status, code, msg); }
[[noreturn]] void wrong() { fail(CHOBO_ERR_INVALID_INPUT, "wrong_password_or_damaged", kWrong); }

void put32(uint8_t* p, uint32_t v) {
    for (int i = 0; i < 4; ++i) p[i] = uint8_t(v >> (8 * i));
}
uint32_t get32(const uint8_t* p) { return uint32_t(p[0]) | uint32_t(p[1]) << 8 | uint32_t(p[2]) << 16 | uint32_t(p[3]) << 24; }

struct File {  // a FILE* that closes itself
    std::FILE* f = nullptr;
    File(const std::string& path, const char* mode) : f(std::fopen(path.c_str(), mode)) {}
    ~File() {
        if (f) std::fclose(f);
    }
    File(const File&) = delete;
    File& operator=(const File&) = delete;
    bool close() {
        int rc = std::fclose(f);
        f = nullptr;
        return rc == 0;
    }
};

size_t read_full(std::FILE* f, uint8_t* buf, size_t n) {  // fewer than n bytes only at the end of the file
    size_t got = 0;
    while (got < n) {
        size_t k = std::fread(buf + got, 1, n - got, f);
        if (k == 0) {
            if (std::ferror(f)) fail(CHOBO_ERR_INVALID_INPUT, "io_error", "cannot read the input file");
            break;
        }
        got += k;
    }
    return got;
}

void write_all(std::FILE* f, const uint8_t* buf, size_t n) {
    if (n && std::fwrite(buf, 1, n, f) != n) fail(CHOBO_ERR_INTERNAL, "io_error", "cannot write the output file");
}

// Wiped on scope exit: key material, plaintext buffers, the password copies.
struct Wipe {
    void* p;
    size_t n;
    ~Wipe() {
        if (p && n) crypto_wipe(p, n);
    }
};

struct Header {
    uint8_t bytes[kHeaderSize];
    Kdf kdf;
    uint32_t chunk = kChunk;
};

bool kdf_ok(const Kdf& k) { return k.p >= 1 && k.p <= kMaxP && k.t >= 1 && k.t <= kMaxT && k.m_kib >= 8 * k.p && k.m_kib <= kMaxMKib; }

// NFC of the password (UTF-8 bytes) into out; the intermediate copies are wiped.
void normalise(const char* pw, size_t len, std::string& out) {
    if (!pw || len == 0) fail(CHOBO_ERR_INVALID_INPUT, "empty_password", "the password is empty");
    uc::u32 cps;
    cps.reserve(len);
    bool ok = uc::utf8_to_u32(std::string_view(pw, len), cps);
    Wipe w1{cps.data(), cps.capacity() * sizeof(char32_t)};
    if (!ok) fail(CHOBO_ERR_INVALID_INPUT, "invalid_password", "the password is not valid UTF-8");
    uc::u32 n = uc::nfc(cps);
    Wipe w2{n.data(), n.capacity() * sizeof(char32_t)};
    out.reserve(n.size() * 4 + 1);
    std::string u = uc::to_utf8(n);
    Wipe w3{u.data(), u.capacity()};
    out.assign(u);
}

void derive(uint8_t key[32], const std::string& pw, const uint8_t salt[16], const Kdf& k) {
    const size_t work_bytes = size_t(k.m_kib) * 1024;
    std::unique_ptr<uint8_t[]> work = std::make_unique<uint8_t[]>(work_bytes);  // bad_alloc -> CHOBO_ERR_NO_MEMORY
    Wipe w{work.get(), work_bytes};
    crypto_argon2_config cfg{CRYPTO_ARGON2_ID, k.m_kib, k.t, k.p};
    crypto_argon2_inputs in{reinterpret_cast<const uint8_t*>(pw.data()), salt, uint32_t(pw.size()), 16};
    crypto_argon2(key, 32, work.get(), cfg, in, crypto_argon2_no_extras);
}

std::string req_path(const J& op, const char* k) {
    if (!op.contains(k) || !op[k].is_string() || op[k].get<std::string>().empty())
        fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", std::string("'") + k + "' must be a file path");
    return op[k].get<std::string>();
}

// 0: not a container (magic differs or file shorter than the magic); 1: magic matches (header may still be bad)
int read_header(std::FILE* f, Header& h, size_t& got) {
    got = read_full(f, h.bytes, kHeaderSize);
    if (got < sizeof kMagic || std::memcmp(h.bytes, kMagic, sizeof kMagic) != 0) return 0;
    return 1;
}

bool header_ok(Header& h, size_t got) {
    if (got < kHeaderSize || h.bytes[8] != kVersion || h.bytes[9] != kKdfArgon2id || h.bytes[10] || h.bytes[11]) return false;
    h.kdf.m_kib = get32(h.bytes + 12);
    h.kdf.t = get32(h.bytes + 16);
    h.kdf.p = get32(h.bytes + 20);
    h.chunk = get32(h.bytes + 64);
    return kdf_ok(h.kdf) && h.chunk >= kMinChunk && h.chunk <= kMaxChunk;
}

void same_paths(const std::string& a, const std::string& b) {
    std::error_code ec;
    if (a == b || (std::filesystem::exists(b, ec) && std::filesystem::equivalent(a, b, ec)))
        fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", "'in' and 'out' are the same file");
}

void finish(File& out, const std::string& tmp, const std::string& path) {
    if (std::fflush(out.f) != 0 || !out.close()) fail(CHOBO_ERR_INTERNAL, "io_error", "cannot write the output file");
    std::error_code ec;
    std::filesystem::rename(tmp, path, ec);
    if (ec) fail(CHOBO_ERR_INTERNAL, "io_error", "cannot move the output into place: " + ec.message());
}

struct TmpGuard {  // removes the temporary output unless the operation completed
    std::string path;
    bool keep = false;
    ~TmpGuard() {
        if (!keep) std::remove(path.c_str());
    }
};

J encrypt(const J& op, const char* password, size_t password_len) {
    std::string pw;
    normalise(password, password_len, pw);
    Wipe wpw{pw.data(), pw.capacity()};
    const std::string in_path = req_path(op, "in"), out_path = req_path(op, "out");
    same_paths(in_path, out_path);
    Kdf kdf;
    if (op.contains("kdf") && !op["kdf"].is_null()) {  // tests: cheaper parameters
        const J& k = op["kdf"];
        if (!k.is_object()) fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", "kdf must be {m_kib, t, p}");
        kdf.m_kib = k.value("m_kib", kdf.m_kib);
        kdf.t = k.value("t", kdf.t);
        kdf.p = k.value("p", kdf.p);
        if (!kdf_ok(kdf)) fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", "kdf parameters out of range");
    }
    File in(in_path, "rb");
    if (!in.f) fail(CHOBO_ERR_INVALID_INPUT, "cannot_open", "cannot open " + in_path);
    Header h;
    std::memcpy(h.bytes, kMagic, sizeof kMagic);
    h.bytes[8] = kVersion;
    h.bytes[9] = kKdfArgon2id;
    h.bytes[10] = h.bytes[11] = 0;
    put32(h.bytes + 12, kdf.m_kib);
    put32(h.bytes + 16, kdf.t);
    put32(h.bytes + 20, kdf.p);
    os_random(h.bytes + 24, 16 + 24);  // salt, nonce
    put32(h.bytes + 64, kChunk);

    uint8_t key[32];
    Wipe wk{key, sizeof key};
    derive(key, pw, h.bytes + 24, kdf);
    crypto_aead_ctx ctx;
    Wipe wc{&ctx, sizeof ctx};
    crypto_aead_init_x(&ctx, key, h.bytes + 40);
    crypto_wipe(key, sizeof key);

    TmpGuard tmp{out_path + ".tmp"};
    File out(tmp.path, "wb");
    if (!out.f) fail(CHOBO_ERR_INVALID_INPUT, "cannot_open", "cannot create " + tmp.path);
    write_all(out.f, h.bytes, kHeaderSize);
    std::vector<uint8_t> plain(kChunk), cipher(kChunk);
    Wipe wp{plain.data(), plain.size()};
    uint8_t ad[kHeaderSize + 1], mac[kMac];
    uint64_t total_in = 0, total_out = kHeaderSize;
    bool first = true;
    while (true) {
        size_t n = read_full(in.f, plain.data(), kChunk);
        const bool final = n < kChunk;
        size_t ad_len = 0;
        if (first) std::memcpy(ad, h.bytes, kHeaderSize), ad_len = kHeaderSize;
        ad[ad_len++] = final ? 1 : 0;
        crypto_aead_write(&ctx, cipher.data(), mac, ad, ad_len, plain.data(), n);
        write_all(out.f, cipher.data(), n);
        write_all(out.f, mac, kMac);
        total_in += n;
        total_out += n + kMac;
        first = false;
        if (final) break;
    }
    finish(out, tmp.path, out_path);
    tmp.keep = true;
    return J{{"out", out_path}, {"bytes_in", total_in}, {"bytes_out", total_out}};
}

J decrypt(const J& op, const char* password, size_t password_len) {
    std::string pw;
    normalise(password, password_len, pw);
    Wipe wpw{pw.data(), pw.capacity()};
    const std::string in_path = req_path(op, "in"), out_path = req_path(op, "out");
    same_paths(in_path, out_path);
    File in(in_path, "rb");
    if (!in.f) fail(CHOBO_ERR_INVALID_INPUT, "cannot_open", "cannot open " + in_path);
    Header h;
    size_t got = 0;
    if (!read_header(in.f, h, got)) fail(CHOBO_ERR_INVALID_INPUT, "not_protected", "the file is not a protected export");
    if (!header_ok(h, got)) wrong();

    uint8_t key[32];
    Wipe wk{key, sizeof key};
    derive(key, pw, h.bytes + 24, h.kdf);
    crypto_aead_ctx ctx;
    Wipe wc{&ctx, sizeof ctx};
    crypto_aead_init_x(&ctx, key, h.bytes + 40);
    crypto_wipe(key, sizeof key);

    TmpGuard tmp{out_path + ".tmp"};
    File out(tmp.path, "wb");
    if (!out.f) fail(CHOBO_ERR_INVALID_INPUT, "cannot_open", "cannot create " + tmp.path);
    std::vector<uint8_t> plain(h.chunk), cipher(size_t(h.chunk) + kMac);
    Wipe wp{plain.data(), plain.size()};
    uint8_t ad[kHeaderSize + 1];
    uint64_t total = 0;
    bool first = true;
    while (true) {
        size_t n = read_full(in.f, cipher.data(), cipher.size());
        if (n < kMac) wrong();  // truncated (a chunk is at least its tag)
        const bool final = n < cipher.size();
        size_t ad_len = 0;
        if (first) std::memcpy(ad, h.bytes, kHeaderSize), ad_len = kHeaderSize;
        ad[ad_len++] = final ? 1 : 0;
        const size_t clen = n - kMac;
        if (crypto_aead_read(&ctx, plain.data(), cipher.data() + clen, ad, ad_len, cipher.data(), clen) != 0) wrong();
        write_all(out.f, plain.data(), clen);
        total += clen;
        first = false;
        if (final) break;
    }
    uint8_t extra;
    if (read_full(in.f, &extra, 1) != 0) wrong();  // bytes after the final chunk
    finish(out, tmp.path, out_path);
    tmp.keep = true;
    return J{{"out", out_path}, {"bytes", total}};
}

J probe(const J& op) {
    const std::string path = req_path(op, "path");
    File in(path, "rb");
    if (!in.f) fail(CHOBO_ERR_INVALID_INPUT, "cannot_open", "cannot open " + path);
    Header h;
    size_t got = 0;
    J out;
    if (!read_header(in.f, h, got)) {
        out["protected"] = false;
        return out;
    }
    out["protected"] = true;
    out["supported"] = header_ok(h, got);
    out["version"] = got > 8 ? J(int(h.bytes[8])) : J(nullptr);
    if (out["supported"].get<bool>())
        out["kdf"] = J{{"name", "argon2id"}, {"m_kib", h.kdf.m_kib}, {"t", h.kdf.t}, {"p", h.kdf.p}};
    else out["kdf"] = nullptr;
    return out;
}

}  // namespace

void os_random(uint8_t* out, size_t n) {
#if defined(_WIN32)
    if (BCryptGenRandom(nullptr, out, ULONG(n), BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0)
        fail(CHOBO_ERR_INTERNAL, "random_failed", "the system random generator failed");
#elif defined(__APPLE__)
    arc4random_buf(out, n);
#else
    size_t got = 0;
    while (got < n) {
        ssize_t k = getrandom(out + got, n - got, 0);
        if (k < 0) {
            if (errno == EINTR) continue;
            fail(CHOBO_ERR_INTERNAL, "random_failed", "the system random generator failed");
        }
        got += size_t(k);
    }
#endif
}

J run(const J& op, const char* password, size_t password_len) {
    if (!op.is_object() || !op.contains("op") || !op["op"].is_string())
        fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", "container op must be {\"op\": probe | encrypt | decrypt, ...}");
    const std::string name = op["op"].get<std::string>();
    if (name == "probe") return probe(op);
    if (name == "encrypt") return encrypt(op, password, password_len);
    if (name == "decrypt") return decrypt(op, password, password_len);
    fail(CHOBO_ERR_INVALID_INPUT, "invalid_input", "unknown container op " + name);
}

}  // namespace chobo::container
