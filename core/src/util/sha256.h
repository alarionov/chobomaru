// SHA-256 (FIPS 180-4): the core's one implementation, used by the store (file hashes, receipt
// content keys) and the model runtime (model / adapter / saved-state hashes).
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>

namespace chobo::util {

class Sha256 {
public:
    Sha256();
    void update(const void* data, size_t n);
    void update(std::string_view s) { update(s.data(), s.size()); }
    std::string hex();  // finishes; lower-case hex of the 32-byte digest

private:
    uint32_t h_[8];
    unsigned char buf_[64];
    size_t used_ = 0;
    uint64_t total_ = 0;
};

inline std::string sha256_hex(const void* data, size_t n) {
    Sha256 s;
    s.update(data, n);
    return s.hex();
}
inline std::string sha256_hex(std::string_view s) { return sha256_hex(s.data(), s.size()); }

}  // namespace chobo::util
