// The core's own SHA-256 (src/util/sha256.h): FIPS 180-4 vectors, and streaming in uneven pieces.
#include <doctest/doctest.h>

#include <string>

#include "util/sha256.h"

using chobo::util::Sha256;
using chobo::util::sha256_hex;

TEST_CASE("sha256 known vectors") {
    CHECK(sha256_hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    CHECK(sha256_hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    CHECK(sha256_hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq") ==
          "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
    CHECK(sha256_hex(std::string(1000000, 'a')) == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0");
}

TEST_CASE("sha256 streaming equals one shot for every split") {
    std::string s;
    for (int i = 0; i < 300; ++i) s.push_back(char(i * 7 + 3));
    const std::string want = sha256_hex(s);
    for (size_t a = 0; a <= s.size(); a += 13)
        for (size_t b = a; b <= s.size(); b += 29) {
            Sha256 h;
            h.update(s.data(), a);
            h.update(s.data() + a, b - a);
            h.update(s.data() + b, s.size() - b);
            CHECK(h.hex() == want);
        }
}
