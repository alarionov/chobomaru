// Password-protected container for the book export file (docs/export-container.md).
// Monocypher 4.0.3: Argon2id (password -> key) and XChaCha20-Poly1305 in chunks (crypto_aead_write/read).
#pragma once

#include <cstddef>
#include <cstdint>
#include <stdexcept>
#include <string>

#include "util/pyjson.h"

namespace chobo::container {

struct Error : std::runtime_error {
    int status;
    std::string code;
    Error(int s, std::string c, const std::string& m) : std::runtime_error(m), status(s), code(std::move(c)) {}
};

struct Kdf {  // Argon2id parameters, stored in the header
    uint32_t m_kib = 65536;  // memory, KiB (64 MiB)
    uint32_t t = 8;          // passes
    uint32_t p = 1;          // lanes (Monocypher computes them one after another)
};

inline constexpr size_t kHeaderSize = 68;
inline constexpr uint32_t kChunk = 65536;  // plaintext bytes per chunk

// The JSON ops of chobo_container: probe, encrypt, decrypt. The password is bytes (UTF-8), normalised to NFC
// here; it is never stored or returned and the core's copies are wiped.
J run(const J& op, const char* password, size_t password_len);

// The OS CSPRNG (getrandom / arc4random_buf / BCryptGenRandom); throws Error on failure.
void os_random(uint8_t* out, size_t n);

}  // namespace chobo::container
