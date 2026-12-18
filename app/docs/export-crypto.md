# Export crypto audit (password-protected `.chobo.enc`, iOS)

Status: audit only, 2026-12-13. No code was changed. Tree `chobo_poc_p15e`. Core references are to
the pass15g core baseline; `src/crypto/container.cpp` is identical in this repository's `core/`.

## 1. Who does the crypto

**Not Dart and not Apple.** The cryptography is in the shared C/C++ core, which uses the third-party library **Monocypher 4.0.3** (C).
- Monocypher's licence is CC0-1.0 or BSD-2-Clause.
- It is pinned in `core/THIRD_PARTY.md:16`, with tarball and file sha256s, and was chosen over libsodium (`THIRD_PARTY.md:63-72`).
- It is compiled as the static library `chobo_monocypher` and linked PRIVATE into `chobo_core` (`core/CMakeLists.txt:133-142`).
- On iOS the core is linked statically into the Runner executable. The export `_chobo_container` is listed in `ios-ocr-src/ios/native/app_exports.txt:6`.

The Dart side only moves files and the password:
- `lib/data/exchange/protected_container.dart:1-10` says so: "The cryptography lives in the CORE … the app never implements crypto in Dart and adds no crypto plugin".
- `CoreProtectedContainer` (`protected_container.dart:122-193`) writes the input to the app's private temp directory, then calls `chobo_container` on the core isolate (`lib/core/engine.dart:184-193`) through FFI (`lib/core/chobo_ffi.dart:51-54,117-121`).
- The password goes as UTF-8 bytes in a separate argument, never inside JSON. It is zeroed after the call (`protected_container.dart:170-177`; `engine.dart:189-191`).
- Wiring: `lib/screens/settings/export_import.dart:34` (`defaultProtectedContainer(hasCore: e?.hasContainer …)`).
- `FakeProtectedContainer` (`protected_container.dart:60-89`) is **not encryption**: a magic string, sha256(password), then the plain bytes. It is used only for host tests or `--dart-define=CHOBO_FAKE_CONTAINER=true` (`:196-202`). The store build never sets that define.
  - Policy suggestion: a test asserting that `build-store.sh` and `install-device.sh` never pass `CHOBO_FAKE_CONTAINER`.

Dart packages (`pubspec.yaml:30-45`, `pubspec.lock`):

| package | version | crypto use |
|---|---|---|
| `crypto` | 3.0.8 | SHA-256 digests only: file identity, the zip's member hashes (`chobo_zip.dart:14`), the model import hash (`model_files.dart:11`), and the fake container. Its own Dart code; no cipher. |
| `archive` | 4.7.1 | zip only. The app calls `ZipEncoder().encodeBytes` and `ZipDecoder().decodeBytes(…, verify: true)` with **no password** (`chobo_zip.dart:57,69`). The package can read password-protected zips (ZipCrypto/AES), but that is never used. |
| `Random.secure()` | (dart:math) | only for unique temp file names (`protected_container.dart:147`), not key material |

Native iOS code: `CryptoKit` is imported in `ios-ocr-src/ios-ocr/ChoboOcrKit/Sources/ChoboOcrKit/PpOcr.swift:14`. It is used only for `SHA256.hash` of the OCR model files (`:81`). Nothing else uses CommonCrypto, Security or the Keychain in `ios-ocr-src` (grep).

## 2. Algorithms and parameters (container version 1)

Sources: `core/docs/export-container.md`, `core/src/crypto/container.{h,cpp}`.

- **KDF: Argon2id** (Monocypher `crypto_argon2`, `CRYPTO_ARGON2_ID`; `container.cpp:123-129`), giving a 32-byte key. There is no secret key and no associated data in the KDF.
  - Defaults (`container.h:20-23`): **m = 65,536 KiB (64 MiB), t = 8 passes, p = 1 lane.**
  - Salt: **16 bytes**, new for every file.
  - Decrypt accepts 8·p ≤ m_kib ≤ 262,144, 1 ≤ t ≤ 64, 1 ≤ p ≤ 8 (`container.cpp:47,105`). Outside these limits a file is "damaged".
  - The app passes no `kdf`, so the defaults always apply.
- **Password handling.** The UTF-8 password is normalised to **NFC** before the KDF (`container.cpp:107-115`). Copies are wiped with `crypto_wipe` (`:95,209,258`). An empty password is refused. The app requires at least 8 characters (`protected_container.dart:24`).
- **Cipher: XChaCha20-Poly1305**, through Monocypher's incremental AEAD (`crypto_aead_init_x` + `crypto_aead_write`/`read`; `container.cpp:206-226,255-276`).
  - Nonce: **24 bytes**, new for every file. HChaCha20 makes a subkey; the last 8 nonce bytes go to a 64-bit-counter ChaCha20.
  - Tag: **16 bytes** of Poly1305 per chunk.
  - Chunks: **65,536 plaintext bytes** each. The last chunk is shorter and may be empty.
  - **Re-keying:** each chunk uses the same nonce under a new key. The new key is bytes 32–63 of ChaCha20 block 0 under the previous key (Monocypher `src/monocypher.c` `crypto_aead_write`, in the pinned third-party tree, see `core/THIRD_PARTY.md`). Chunks can therefore only be read in order.
  - Associated data: chunk 1 = the 68-byte header + a final flag; later chunks = the final flag (1 on the last chunk). This authenticates the header and detects truncation, reordering and dropped chunks.
- **Randomness.** The OS CSPRNG: Apple `arc4random_buf`; Linux/Android `getrandom`; Windows `BCryptGenRandom` (`container.cpp:310-325`).
- **Errors.** One answer, `wrong_password_or_damaged`, for a wrong password and for any damage (`container.cpp:48-51`).

**File header (68 bytes, little-endian), then the chunks:**
```
off size
  0   8  "CHOBOENC"                      magic (container.cpp:43; Dart probe protected_container.dart:129)
  8   1  version = 1
  9   1  KDF id = 1 (Argon2id)
 10   2  flags = 0
 12   4  m_kib
 16   4  t
 20   4  p
 24  16  salt
 40  24  nonce
 64   4  chunk size (65536)
 68   …  chunks: ciphertext || 16-byte tag
```
Overhead: 68 bytes + 16 bytes per chunk.

## 3. Other encryption in the app

- **Network / HTTPS: none.** The app makes no network calls.
  - There is no `ITSAppUsesNonExemptEncryption`, network key or ATS exception in `ios-ocr-src/ios/Runner/Info.plist`.
  - `docs/release-checklist.md` C checks that no `socket`/`connect`/`getaddrinfo` imports reach Runner or the plugins.
  - llama.cpp's vendored cpp-httplib is linked PRIVATE, with no network symbol in the core (`THIRD_PARTY.md:21-22`, test `no_network_symbols`). It is built without TLS.
  - ONNX Runtime is pinned to 1.28 because 1.29+ adds the Network/Security frameworks (`chobo_poc_v4b/docs/ios-device-run.md` section 8).
- **Flutter.framework (the engine).** It contains BoringSSL for `dart:io` TLS, as in every Flutter app. The app never opens a socket. This was not verified on this binary; a `strings`/`nm` check on the built Flutter.framework would confirm it.
- **Stored data is not encrypted by the app:**
  - The book is plain SQLite 3.55.0, with no SEE or SQLCipher (`THIRD_PARTY.md:15`).
  - Exports without a password are plain zips.
  - iOS Data Protection (the OS file encryption) applies at whatever default class the app has; the app sets no explicit class.
- **Hashes, not encryption:** SHA-256 in the core (its own `src/util/sha256.cpp`, `THIRD_PARTY.md:23-26`), in Dart `crypto` and in CryptoKit `SHA256` (OCR).

## 4. Cost of switching iOS to Apple's implementation (byte-compatible)

Apple offers:
- CryptoKit: `AES.GCM` and `ChaChaPoly`, which is IETF ChaCha20-Poly1305 with a 12-byte nonce. It has no XChaCha, no raw ChaCha20 keystream and no Argon2.
- CommonCrypto: PBKDF2 (`CCKeyDerivationPBKDF`) and AES. It has no Argon2 and no ChaCha.

What byte compatibility with version 1 would need:
1. **Argon2id.** Apple has none, so Monocypher (or another library) stays for the KDF. This alone keeps third-party crypto in the binary.
2. **HChaCha20** (the XChaCha subkey). It is not in CryptoKit, so it would need its own ChaCha20 core.
3. **The per-chunk AEAD.** It can be expressed in CryptoKit: `ChaChaPoly.seal(chunk, using: k_i, nonce: 00000000‖nonce[16..24], authenticating: ad)` gives the same ciphertext and tag as Monocypher's step. The djb 64-bit counter equals the IETF 32-bit counter with a zero prefix while the counter is below 2³², and RFC 8439 builds its MAC the same way as `lock_auth`.
4. **Re-keying.** It needs bytes 32–63 of ChaCha20 block 0. CryptoKit never exposes block 0, because its AEAD uses block 0 only for the Poly1305 key. So this also needs its own ChaCha20 block function.

**Conclusion: a byte-compatible file cannot be made with Apple APIs alone.** Points 1, 2 and 4 keep non-Apple crypto code (Monocypher or a hand-written ChaCha20/HChaCha20). A mixed version would cost about 2–3 days, Swift plus a platform channel plus cross-tests against core vectors. It would gain nothing for export classification and would add a second implementation to keep in step with Android.

**A new format (version 2) using only Apple primitives**, for example PBKDF2-HMAC-SHA256 plus AES-256-GCM in a chunked STREAM construction:
- It breaks compatibility: version 1 files would need the core reader anyway. The owner's v8b → v9 move uses password exports (an internal install note, not in this repository). Monocypher therefore stays in the binary for decryption, and the export-compliance facts do not change.
- Android would need its own version 2 implementation (javax.crypto), or the core would implement version 2 with its own code, which is again not Apple crypto.
- PBKDF2 is not memory-hard. The KDF gets weaker against GPU guessing unless the iterations are very high, which makes phones slow.
- Estimated cost: about 4–6 days (format spec, core or two native implementations, a version 1 reader kept, migration UI and copy, tests, device timing).

**Recommendation: do not switch.** Keep Monocypher in the core: one implementation, byte-identical on iOS and Android, with test vectors (RFC 9106 Argon2id, draft-irtf-cfrg-xchacha A.3.1; `THIRD_PARTY.md:72`).

## 5. Facts for the export-compliance answer (`ITSAppUsesNonExemptEncryption`)

These are facts about the code, not legal advice. The value is the owner's call (the App Store launch checklist, section 6, Q5; an internal note, not in this repository).

- The app **contains and uses encryption**: XChaCha20-Poly1305 with an Argon2id-derived key.
- **The implementation is not Apple's.** It is Monocypher 4.0.3, open source and statically linked through the core.
- **The algorithms are standard and published, not proprietary:** Argon2id (RFC 9106), ChaCha20-Poly1305 (RFC 8439) and XChaCha20 (draft-irtf-cfrg-xchacha).
- **Purpose: only the user's own data at rest.** It protects a book export file the user creates with an optional password and later imports. It does not encrypt communication: the app has no network code at all. There is no key exchange or public-key cryptography, and no keys are stored. The key exists only in memory during the call and is derived from a password the user types each time.
- It is **not a security or encryption product.** Encryption is a minor optional feature of a household account book. The user ticks "With password" on export.
- **Other crypto in the binary:**
  - SHA-256 hashing: core, Dart `crypto` and CryptoKit, for file identity and integrity, not confidentiality.
  - BoringSSL inside Flutter.framework, never used (no sockets).
  - The `archive` package's zip-password code, never called.
- **Info.plist today has no `ITSAppUsesNonExemptEncryption`** (`ios-ocr-src/ios/Runner/Info.plist`). Until the key is added, App Store Connect asks the question on every upload.
- Apple's own guidance (checklist section 6): standard algorithms not provided by the OS may need a French declaration if the app is distributed in France, and Apple notes that a US annual self-classification report may apply.

## 6. Open questions
1. The owner's legal call: the `ITSAppUsesNonExemptEncryption` value, and France in or out of v1.
2. Optional confirmation: a `strings` check on the release `Flutter.framework` for BoringSSL, to record the fact.
3. Optional: time `encrypt` of an empty file on the phone. The Argon2 time is an estimate of about 0.2 s on A16 (`export-container.md`) and has not been measured.
