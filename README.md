# Chobomaru Kakeibo (ちょうぼまる家計簿)

A household account book for iPhone that reads receipts on the device. You take or pick a photo of a receipt; the
phone reads it with on-device OCR and an on-device language model, and the result goes into your household book.
Receipts, photos and the book stay on the phone: the app sends none of them anywhere.

## What is here

- `app/`: the Flutter app (iOS). This is the source App Store build 6 was made from. Machine-specific paths in comments,
  docs and test helpers were made generic for publication; app code is unchanged.
- `core/`: the C++ core the app links (receipt logic, the book store, export container, model runtime glue).

## What is not here

- Model weights: the language model, its receipt-reading adapter and the PP-OCR models are not in this repository
  and are not redistributed. They are obtained separately under their own licences (see `THIRD_PARTY_NOTICES.md`).
- Prebuilt frameworks and third-party C/C++ sources (ONNX Runtime, llama.cpp, SQLite, Monocypher, nlohmann/json);
  `core/THIRD_PARTY.md` pins their versions and hashes.
- Build scripts and build instructions: cleaned versions are still to follow, so the repository does not build
  as-is yet. Some tests that check those scripts will fail until they are published.

## Licence

Apache License 2.0, see `LICENSE` and `NOTICE`. Third-party components: `THIRD_PARTY_NOTICES.md`.

## Contact

chobomaru@kmgn.ai
