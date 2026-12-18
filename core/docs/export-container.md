# Password-protected export file (container) — 2026-12-12

The owner can put a password on the book export: the zip the app builds, holding the CSV, `rows.json` and
the settings. On import the app asks for the password when the file needs one. The cryptography is in the
shared core, so iOS and Android produce and read byte-compatible files. Code: `src/crypto/container.{h,cpp}`.
Tests: `tests/test_container.cpp` and `bindings/python/tests/test_container_binding.py`.

## API: one new export (32 in all)

```c
int chobo_container(const char* op_json, const char* password, size_t password_len, char** out_json);
```

| op | result |
|---|---|
| `{"op":"probe","path"}` (password may be NULL) | `{"protected": false}` or `{"protected": true, "supported": bool, "version": 1, "kdf": {"name":"argon2id","m_kib","t","p"} \| null}` |
| `{"op":"encrypt","in","out"}` | `{"out", "bytes_in", "bytes_out"}` |
| `{"op":"decrypt","in","out"}` | `{"out", "bytes"}` |

**Why a new export instead of a JSON op.** The password is passed as bytes (`password`, `password_len`),
never inside JSON:
- JSON text is copied into parser allocations that the core cannot wipe;
- the app may log op strings;
- a JSON op would put the password in the same channel as everything else.

The app must add `_chobo_container` to `apps/chobo_poc/ios/native/app_exports.txt`, and its export-count
check becomes 32. The Android version script (`chobo_*`) needs no change.

**Errors** (`chobo_last_error`):

| status | code | when |
|---|---|---|
| `CHOBO_ERR_INVALID_INPUT` | `wrong_password_or_damaged` | Message `wrong password or damaged file`. The only error for: a wrong password, any altered byte after the magic, a truncated file, extra bytes at the end, reordered chunks, and header parameters out of range. |
| `CHOBO_ERR_INVALID_INPUT` | `not_protected` | The file does not start with the magic. Use `probe` first. |
| `CHOBO_ERR_INVALID_INPUT` | `empty_password` | An empty or NULL password. |
| `CHOBO_ERR_INVALID_INPUT` | `invalid_password` | The password is not UTF-8. |
| `CHOBO_ERR_INVALID_INPUT` | `cannot_open` | A file cannot be opened. |
| `CHOBO_ERR_INVALID_INPUT` | `io_error` | A read error. |
| `CHOBO_ERR_INTERNAL` | `io_error` | A write or rename error. |
| `CHOBO_ERR_INTERNAL` | `random_failed` | The OS random generator failed. |
| `CHOBO_ERR_NO_MEMORY` | `no_memory` | The 64 MiB key-derivation area cannot be allocated. |

Output goes to `<out>.tmp` and is renamed over `out` only when the whole operation has succeeded. On any
failure `out` is untouched and the `.tmp` file is removed. Decrypt writes only chunks that have been
authenticated, and even those are deleted with the `.tmp` if a later chunk fails. `in` and `out` must be
different files.

## Format (version 1)

```
offset size
 0      8   "CHOBOENC"
 8      1   version = 1
 9      1   KDF id = 1 (Argon2id)
10      2   flags = 0
12      4   m_kib   (little endian)   memory of Argon2id, KiB
16      4   t       passes
20      4   p       lanes
24     16   salt    (OS CSPRNG, new per file)
40     24   nonce   (OS CSPRNG, new per file)
64      4   chunk   plaintext bytes per chunk (65536)
68      …   chunks: ciphertext + 16-byte Poly1305 tag
```

- **Key:** `Argon2id(password, salt, m_kib, t, p)` gives 32 bytes. There is no secret key and no associated
  data in the KDF.
- **Chunks:** Monocypher's incremental AEAD: `crypto_aead_init_x(key, nonce)`, then one `crypto_aead_write`
  per chunk. This is XChaCha20-Poly1305, and each chunk uses a fresh key derived from the running state, so
  chunks can only be read in order.
  - Every chunk carries `chunk` plaintext bytes except the last, which carries fewer, possibly 0. A file
    whose size is a multiple of 64 KiB ends with an empty final chunk.
  - The associated data of the first chunk is the whole 68-byte header followed by the final flag. The
    associated data of every other chunk is just the final flag (1 on the last chunk, else 0). So the header
    is authenticated, and a dropped final chunk or a truncation at a chunk boundary is detected.
- **Streaming:** the file is never in memory. Each direction uses two 64 KiB buffers plus the Argon2 work
  area. Measured on this PC: a 100 MB file encrypted and then decrypted in 1.3 s, with a peak RSS of 72 MiB
  for the process (64 MiB of it is the Argon2 area).
- **Parameter limits on decrypt:** 8·p ≤ m_kib ≤ 262144 (256 MiB), 1 ≤ t ≤ 64, 1 ≤ p ≤ 8,
  1 KiB ≤ chunk ≤ 1 MiB. Outside these limits a file is "damaged", so a crafted header cannot make the app
  allocate gigabytes. `encrypt` takes `"kdf": {m_kib, t, p}` within the same limits. The tests use this for
  speed; the app should not pass it.
- **A future version** changes the version byte. `probe` then says `supported: false`.

## Key derivation parameters: Argon2id, m = 64 MiB, t = 8, p = 1

| machine (Monocypher, one thread) | 64 MiB, t = 8 |
|---|---|
| this PC (x86-64 desktop core) | 0.30 s |
| Apple M1 Max (owner's Mac) | 0.21 s |
| iPhone 15 (A16), estimate | ≈ 0.2 s (A16 single-core and memory bandwidth are at least M1-class) |
| mid-range Android (Cortex-A76/A78 class, LPDDR4X), estimate | ≈ 0.6–0.9 s (about 3–4× slower than M1 on memory-hard work) |

- **Memory:** 64 MiB was chosen as the budget the app can afford next to a loaded, memory-mapped 3 GB
  model. It is allocated only for the length of the call and wiped and freed afterwards.
- **Passes:** t = 8 puts the slower phone class at about 0.5–1 s. The iPhone is below that range: the
  parameters are set by the slowest supported phone.
- **Not measured on phones:** the phone figures are estimates. The app agent can time an `encrypt` of an
  empty file on device; nearly all of that time is the KDF.
- **Changing the defaults later** breaks nothing: the parameters are stored in each file, and old files
  stay readable within the decrypt limits.
- **Lanes:** p = 1 because Monocypher computes lanes one after another, so more lanes would cost time
  without making an attacker's work harder.

**Randomness:** the salt and nonce come from the OS CSPRNG:
- Linux and Android: `getrandom` (Android API 28+);
- Apple: `arc4random_buf`;
- Windows: `BCryptGenRandom`.

The core has no generator of its own.

## Passwords

- **Normalisation:** the password is taken as UTF-8 and normalised to **NFC** (Unicode 15.0, the same data
  as the rest of the core) before the KDF. A password typed with a precomposed `é` therefore opens a file made
  with `e` + U+0301, and `パ` works whether it was typed as U+30D1 or as U+30CF U+309A.
  - NFC, not NFKC: full-width and half-width forms (`ｱ` vs `ア`) and other compatibility characters remain
    different passwords.
  - The canonical decomposition table is `src/unicode/nfc_canon.inc`, generated by
    `tools/spec/gen_nfc_table.py`. It is kept outside `data/` so the spec hash does not change.
- **Handling:** the password is never stored, never written to a file, never logged, and never in result
  or error JSON (the tests check this).
- **Wiping:** the core wipes its own copies (`crypto_wipe`) when the call ends: the UTF-32 and UTF-8
  normalisation buffers, the derived key, the AEAD state, the plaintext buffer and the Argon2 work area. It
  cannot wipe the caller's buffer. The app should keep the password in a byte array it clears after the call,
  not in an immutable string. Python `bytes` in the binding cannot be cleared; that is acceptable for tests
  only.
- **Strength:** an empty password is refused. A minimum length or strength rule is a UI decision for the
  app.

## What this protects against, and what it does not

**Protects:**
- Anyone who gets the exported file without the password (a lost phone backup, a file left in cloud storage,
  a mail attachment). They cannot read the book: without the password the content is XChaCha20 ciphertext
  under a 256-bit key.
- Offline password guessing is slowed: every guess costs one Argon2id run of 64 MiB and 8 passes, about
  0.2–0.3 s and 64 MiB on a desktop core. A random salt per file defeats precomputed tables.
- Any modification of the file, whether accidental (a broken copy) or deliberate (altered amounts, swapped
  or removed chunks, a truncated file), is detected before any of it is imported. The report gives no hint
  of which of the two happened.

**Does not protect:**
- **Weak passwords.** Argon2 only slows guessing. A short or common password can still be found by an
  attacker with GPUs and time. The app should encourage a long passphrase.
- **Metadata.** The file size, roughly the size of the book, is visible. So are the fact that the file is a
  chobo export (the magic) and the KDF parameters.
- **A compromised device.** Malware, a keylogger or screen capture while the password is typed, or anyone
  who can read the app's memory during the call.
- **The unencrypted book.** The app's own database on the phone, unencrypted exports made without a
  password, and the plaintext zip if the app writes it to disk before encrypting (it should use its private
  temp directory and delete the file right after).
- **Forgetting the password.** There is no recovery. A forgotten password means the export cannot be opened.
- **Replay of an older export.** A valid older file made with the same password decrypts fine. It is
  authentic, just old.
- **Side channels.** Monocypher is constant-time for secrets, but the core does not defend against power or
  EM attacks on a device in an attacker's hands.
