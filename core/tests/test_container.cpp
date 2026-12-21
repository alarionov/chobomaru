// Password-protected export container (src/crypto/container.cpp, docs/export-container.md) through the C ABI.
#include <doctest/doctest.h>

#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <random>
#include <string>
#include <vector>

#include <sys/resource.h>
#include <unistd.h>

#include "chobo.h"
#include "monocypher.h"
#include "unicode/ucd.h"
#include "util/pyjson.h"

namespace fs = std::filesystem;

namespace {

std::string dir() {
    static std::string d = [] {
        fs::path p = fs::temp_directory_path() / ("chobo-container-" + std::to_string(getpid()));
        fs::create_directories(p);
        return p.string();
    }();
    return d;
}

std::vector<uint8_t> unhex(const std::string& h) {
    std::vector<uint8_t> v;
    for (size_t i = 0; i + 1 < h.size(); i += 2) v.push_back(uint8_t(std::stoi(h.substr(i, 2), nullptr, 16)));
    return v;
}
std::string hex(const uint8_t* p, size_t n) {
    static const char* d = "0123456789abcdef";
    std::string s;
    for (size_t i = 0; i < n; ++i) s += d[p[i] >> 4], s += d[p[i] & 15];
    return s;
}

std::string read_file(const std::string& p) {
    std::ifstream f(p, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(f), {});
}
void write_file(const std::string& p, const std::string& s) {
    std::ofstream f(p, std::ios::binary | std::ios::trunc);
    f.write(s.data(), std::streamsize(s.size()));
}

struct Res {
    int rc;
    chobo::J out;
    chobo::J err;
};

Res call(const chobo::J& op, const std::string* pw) {
    char* out = nullptr;
    int rc = chobo_container(op.dump().c_str(), pw ? pw->data() : nullptr, pw ? pw->size() : 0, &out);
    Res r{rc, nullptr, chobo::J::parse(chobo_last_error(nullptr))};
    if (out) {
        r.out = chobo::J::parse(out);
        chobo_free(out);
    }
    return r;
}

const chobo::J kCheap = {{"m_kib", 64}, {"t", 1}, {"p", 1}};  // tests only: fast

Res enc(const std::string& in, const std::string& out, const std::string& pw, const chobo::J& kdf = kCheap) {
    chobo::J op = {{"op", "encrypt"}, {"in", in}, {"out", out}};
    if (!kdf.is_null()) op["kdf"] = kdf;
    return call(op, &pw);
}
Res dec(const std::string& in, const std::string& out, const std::string& pw) {
    return call({{"op", "decrypt"}, {"in", in}, {"out", out}}, &pw);
}

bool is_wrong(const Res& r) {
    return r.rc == CHOBO_ERR_INVALID_INPUT && r.err["code"] == "wrong_password_or_damaged" &&
           r.err["message"] == "wrong password or damaged file";
}

std::string random_bytes(size_t n, unsigned seed) {
    std::mt19937 g(seed);
    std::string s(n, '\0');
    for (auto& c : s) c = char(g());
    return s;
}

}  // namespace

TEST_CASE("container: library known-answer vectors (RFC 9106 Argon2id, XChaCha20-Poly1305 draft A.3.1)") {
    {  // RFC 9106 section 5.3
        std::vector<uint8_t> pw(32, 0x01), salt(16, 0x02), secret(8, 0x03), ad(12, 0x04), work(32 * 1024);
        uint8_t tag[32];
        crypto_argon2_config cfg{CRYPTO_ARGON2_ID, 32, 3, 4};
        crypto_argon2_inputs in{pw.data(), salt.data(), 32, 16};
        crypto_argon2_extras ex{secret.data(), ad.data(), 8, 12};
        crypto_argon2(tag, 32, work.data(), cfg, in, ex);
        CHECK(hex(tag, 32) == "0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659");
    }
    {  // draft-irtf-cfrg-xchacha-03 A.3.1 (AEAD_XChaCha20_Poly1305)
        const std::string pt = "Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.";
        auto key = unhex("808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f");
        auto nonce = unhex("404142434445464748494a4b4c4d4e4f5051525354555657");
        auto ad = unhex("50515253c0c1c2c3c4c5c6c7");
        std::vector<uint8_t> ct(pt.size());
        uint8_t mac[16];
        crypto_aead_lock(ct.data(), mac, key.data(), nonce.data(), ad.data(), ad.size(), reinterpret_cast<const uint8_t*>(pt.data()), pt.size());
        CHECK(hex(ct.data(), ct.size()) ==
              "bd6d179d3e83d43b9576579493c0e939572a1700252bfaccbed2902c21396cbb731c7f1b0b4aa6440bf3a82f4eda7e39ae64c6708c54c216cb96b72e1213b452"
              "2f8c9ba40db5d945b11b69b982c1bb9e3f3fac2bc369488f76b2383565d3fff921f9664c97637da9768812f615c68b13b52e");
        CHECK(hex(mac, 16) == "c0875924c1c7987947deafd8780acf49");
    }
}

TEST_CASE("container: NFC (passwords)") {
    using chobo::uc::nfc;
    using chobo::uc::u32;
    CHECK(nfc(U"é") == u32(U"é"));
    CHECK(nfc(U"Å") == u32(U"Å"));               // ANGSTROM SIGN -> Å (a canonical singleton)
    CHECK(nfc(U"각") == u32(U"각"));    // jamo -> 각
    CHECK(nfc(U"ｱ") == u32(U"ｱ"));                // NFC keeps compatibility forms (ｱ); NFKC would not
    CHECK(nfc(U"パ") == u32(U"パ"));          // ハ + ゜ -> パ
    CHECK(nfc(U"q̣̇") == u32(U"q̣̇"));  // canonical order, nothing composes
    CHECK(nfc(U"ḍ̇") == u32(U"ḍ̇"));    // UAX #15 example: ḋ + dot below -> ḍ + dot above
}

TEST_CASE("container: round trip, probe, sizes around the chunk") {
    const std::string pw = "correct horse battery staple";
    for (size_t n : {size_t(0), size_t(1), size_t(65535), size_t(65536), size_t(65537), size_t(3 * 65536), size_t(200000)}) {
        const std::string in = dir() + "/plain.bin", ct = dir() + "/enc.bin", back = dir() + "/back.bin";
        const std::string data = random_bytes(n, unsigned(n));
        write_file(in, data);
        Res e = enc(in, ct, pw);
        REQUIRE(e.rc == CHOBO_OK);
        CHECK(e.out["bytes_in"] == n);
        const size_t chunks = n / 65536 + 1;
        CHECK(e.out["bytes_out"] == 68 + n + 16 * chunks);
        CHECK(fs::file_size(ct) == 68 + n + 16 * chunks);
        CHECK(!fs::exists(ct + ".tmp"));
        Res p = call({{"op", "probe"}, {"path", ct}}, nullptr);
        REQUIRE(p.rc == CHOBO_OK);
        CHECK(p.out.dump() == R"({"kdf":{"m_kib":64,"name":"argon2id","p":1,"t":1},"protected":true,"supported":true,"version":1})");
        Res d = dec(ct, back, pw);
        REQUIRE(d.rc == CHOBO_OK);
        CHECK(d.out["bytes"] == n);
        CHECK(read_file(back) == data);
        // a fresh salt and nonce each time
        Res e2 = enc(in, dir() + "/enc2.bin", pw);
        REQUIRE(e2.rc == CHOBO_OK);
        CHECK(read_file(dir() + "/enc2.bin").substr(24, 40) != read_file(ct).substr(24, 40));
    }
    write_file(dir() + "/zip.bin", "PK\x03\x04 not protected");
    Res p = call({{"op", "probe"}, {"path", dir() + "/zip.bin"}}, nullptr);
    CHECK(p.out.dump() == R"({"protected":false})");
    std::string pw2 = "x";
    Res d = dec(dir() + "/zip.bin", dir() + "/o.bin", pw2);
    CHECK(d.rc == CHOBO_ERR_INVALID_INPUT);
    CHECK(d.err["code"] == "not_protected");
}

TEST_CASE("container: default parameters, wrong password, tampering, truncation, empty password") {
    const std::string in = dir() + "/t-plain.bin", ct = dir() + "/t-enc.bin", out = dir() + "/t-out.bin";
    const std::string data = random_bytes(2 * 65536 + 100, 7);
    write_file(in, data);
    const std::string pw = "hunter2-パスワード";
    Res e = enc(in, ct, pw, nullptr);  // the defaults: 64 MiB, 8 passes, 1 lane
    REQUIRE(e.rc == CHOBO_OK);
    Res p = call({{"op", "probe"}, {"path", ct}}, nullptr);
    CHECK(p.out["kdf"].dump() == R"({"m_kib":65536,"name":"argon2id","p":1,"t":8})");
    REQUIRE(dec(ct, out, pw).rc == CHOBO_OK);
    CHECK(read_file(out) == data);
    fs::remove(out);

    // the password never appears in results or errors
    std::string wrongpw = "hunter3-パスワード";
    Res w = dec(ct, out, wrongpw);
    CHECK(is_wrong(w));
    CHECK(!fs::exists(out));
    CHECK(!fs::exists(out + ".tmp"));
    CHECK(std::string(chobo_last_error(nullptr)).find("hunter") == std::string::npos);
    CHECK(e.out.dump().find("hunter") == std::string::npos);

    // every header byte flipped, re-encrypted with cheap parameters so the loop is fast
    REQUIRE(enc(in, ct, pw).rc == CHOBO_OK);
    const std::string good = read_file(ct);
    const std::string bad = dir() + "/t-bad.bin";
    for (size_t i = 0; i < 68; ++i) {
        std::string t = good;
        t[i] = char(t[i] ^ 0x01);
        write_file(bad, t);
        Res r = dec(bad, out, pw);
        if (i < 8) {
            CHECK(r.err["code"] == "not_protected");  // the magic is the file type, not a secret
        } else {
            INFO("header byte " << i);
            CHECK(is_wrong(r));
        }
        CHECK(!fs::exists(out));
    }
    // body bytes: first ciphertext byte, a tag byte, a byte of the last chunk
    for (size_t i : {size_t(68), size_t(68 + 65536), size_t(68 + 65536 + 16 + 5), good.size() - 1}) {
        std::string t = good;
        t[i] = char(t[i] ^ 0x80);
        write_file(bad, t);
        CHECK(is_wrong(dec(bad, out, pw)));
        CHECK(!fs::exists(out));
    }
    // truncated anywhere, or a byte appended
    for (size_t len : {size_t(8), size_t(40), size_t(67), size_t(68), size_t(68 + 15), size_t(68 + 65552), size_t(68 + 2 * 65552),
                       good.size() - 1}) {
        write_file(bad, good.substr(0, len));
        INFO("length " << len);
        CHECK(is_wrong(dec(bad, out, pw)));
    }
    write_file(bad, good + "x");
    CHECK(is_wrong(dec(bad, out, pw)));
    // a file whose size is a multiple of the chunk: dropping the empty final chunk is detected
    const std::string even = std::string(2 * 65536, 'a');
    write_file(in, even);
    REQUIRE(enc(in, ct, pw).rc == CHOBO_OK);
    const std::string g2 = read_file(ct);
    REQUIRE(g2.size() == 68 + 2 * 65552 + 16);
    write_file(bad, g2.substr(0, 68 + 2 * 65552));
    CHECK(is_wrong(dec(bad, out, pw)));
    // swapping two full chunks
    {
        std::string t = g2.substr(0, 68) + g2.substr(68 + 65552, 65552) + g2.substr(68, 65552) + g2.substr(68 + 2 * 65552);
        write_file(bad, t);
        CHECK(is_wrong(dec(bad, out, pw)));
    }

    // empty password refused, both ways; a NULL password too
    std::string empty;
    Res r1 = enc(in, ct, empty);
    CHECK(r1.rc == CHOBO_ERR_INVALID_INPUT);
    CHECK(r1.err["code"] == "empty_password");
    CHECK(dec(ct, out, empty).err["code"] == "empty_password");
    CHECK(call({{"op", "decrypt"}, {"in", ct}, {"out", out}}, nullptr).err["code"] == "empty_password");
    std::string bad_utf8 = "\xff\xfe";
    CHECK(enc(in, ct, bad_utf8).err["code"] == "invalid_password");
    // misuse
    CHECK(enc(in, in, pw).rc == CHOBO_ERR_INVALID_INPUT);
    char* o = nullptr;
    CHECK(chobo_container(nullptr, nullptr, 0, &o) == CHOBO_ERR_INVALID_ARGUMENT);
    CHECK(chobo_container(R"({"op":"probe","path":"x"})", nullptr, 0, nullptr) == CHOBO_ERR_INVALID_ARGUMENT);
}

TEST_CASE("container: Unicode passwords are NFC-normalised") {
    const std::string in = dir() + "/u-plain.bin", ct = dir() + "/u-enc.bin", out = dir() + "/u-out.bin";
    write_file(in, "家計簿");
    const std::string composed = "caf\xC3\xA9 \xE3\x83\x91\xE3\x82\xB9";            // café パス (precomposed)
    const std::string decomposed = "cafe\xCC\x81 \xE3\x83\x8F\xE3\x82\x9A\xE3\x82\xB9";  // e + U+0301, ハ + U+309A
    REQUIRE(enc(in, ct, decomposed).rc == CHOBO_OK);
    REQUIRE(dec(ct, out, composed).rc == CHOBO_OK);
    CHECK(read_file(out) == "家計簿");
    const std::string fullwidth = "caf\xC3\xA9 \xEF\xBE\x8A\xEF\xBE\x9F\xEF\xBD\xBD";  // half-width ﾊﾟｽ: not the same under NFC
    CHECK(is_wrong(dec(ct, out, fullwidth)));
    const std::string emoji = "\xF0\x9F\x94\x91 key \xF0\x9F\x8F\xA0";
    REQUIRE(enc(in, ct, emoji).rc == CHOBO_OK);
    CHECK(dec(ct, out, emoji).rc == CHOBO_OK);
}

TEST_CASE("container: a 100 MB file streams in bounded memory") {
    const std::string in = dir() + "/big.bin", ct = dir() + "/big.enc", out = dir() + "/big.out";
    {
        std::ofstream f(in, std::ios::binary | std::ios::trunc);
        std::string block = random_bytes(1 << 20, 11);
        for (int i = 0; i < 100; ++i) {
            block[0] = char(i);
            f.write(block.data(), std::streamsize(block.size()));
        }
    }
    struct rusage u0;
    getrusage(RUSAGE_SELF, &u0);
    const std::string pw = "big file";
    REQUIRE(enc(in, ct, pw, nullptr).rc == CHOBO_OK);  // default parameters (64 MiB work area)
    REQUIRE(dec(ct, out, pw).rc == CHOBO_OK);
    struct rusage u1;
    getrusage(RUSAGE_SELF, &u1);
    // peak RSS grew by the Argon2 work area and a few chunk buffers, never by the file. ru_maxrss is in KiB on
    // Linux and in bytes on macOS.
#ifdef __APPLE__
    const long long kib0 = u0.ru_maxrss / 1024, kib1 = u1.ru_maxrss / 1024;
#else
    const long long kib0 = u0.ru_maxrss, kib1 = u1.ru_maxrss;
#endif
    MESSAGE("peak RSS before " << kib0 / 1024 << " MiB, after " << kib1 / 1024 << " MiB");
    CHECK(kib1 - kib0 < 80 * 1024);
    CHECK(fs::file_size(out) == fs::file_size(in));
    std::ifstream a(in, std::ios::binary), b(out, std::ios::binary);
    std::vector<char> x(1 << 20), y(1 << 20);
    bool same = true;
    while (a.read(x.data(), std::streamsize(x.size())) || a.gcount()) {
        b.read(y.data(), std::streamsize(y.size()));
        if (a.gcount() != b.gcount() || std::memcmp(x.data(), y.data(), size_t(a.gcount())) != 0) same = false;
    }
    CHECK(same);
    fs::remove_all(dir());
}
