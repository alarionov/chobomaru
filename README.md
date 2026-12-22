# Chobomaru Kakeibo (ちょうぼまる家計簿)

A household account book for iPhone that reads receipts on the device. You take or pick a photo of a receipt; the
phone reads it with on-device OCR and an on-device language model, and the result goes into your household book.
Receipts, photos and the book stay on the phone: the app sends none of them anywhere.

- App Store: https://apps.apple.com/jp/app/id6846636865
- Website: https://chobomaru.kmgn.ai

## What is here

- `app/`: the Flutter app (iOS). This is the source the App Store version 1.0 (build 6) was made from, plus build
  scripts for a public checkout (`app/tool/ios/`) and test changes that let the test suite run without the private
  build scripts. Machine-specific paths in comments, docs and test helpers were made generic for publication; app
  code is unchanged.
- `core/`: the C++ core the app links (receipt logic, the book store, export container, model runtime glue), with
  `core/scripts/` to fetch its pinned third-party sources and to run its tests.

How to build and run it (tests, the core, the app in the iOS Simulator, your own iPhone): `app/README.md`.

## What is not here

- Model files: the language model (Gemma 4 E2B, quantised GGUF), the receipt-reading add-on (a LoRA adapter) and
  the PP-OCR models are not in this repository. They are published on Hugging Face (see "Model files" below);
  `app/README.md` says where each file goes and what works without them.
- Prebuilt frameworks and third-party C/C++ sources (ONNX Runtime, llama.cpp, SQLite, Monocypher, nlohmann/json,
  doctest). Scripts fetch them at pinned versions and check their hashes (`core/THIRD_PARTY.md`).
- The App Store configuration: signing, the store bundle id's provisioning, the subscription product and the
  Apple-hosted asset packs belong to the publisher's App Store Connect account. A build from this repository uses its
  own bundle id and signing team; it can test the subscription screens only with the local StoreKit configuration.
- The private build, upload and simulator-journey scripts and the working notes. Some tests check those scripts;
  they skip on a public checkout and say why.


## Model files

The model files the app uses are published on Hugging Face, each with its licence and attribution notices:

- [chobomaru-gemma-4-e2b-it-q4km-gguf](https://huggingface.co/alarionov/chobomaru-gemma-4-e2b-it-q4km-gguf): the language model of app version
  1.0, an unchanged copy of Unsloth's Q4_K_M GGUF of Gemma 4 E2B-it.
- [chobomaru-gemma-4-e2b-it-w5-gguf](https://huggingface.co/alarionov/chobomaru-gemma-4-e2b-it-w5-gguf): the smaller, reduced-vocabulary
  version of that model, prepared for app version 1.0.1.
- [chobomaru-receipt-lora](https://huggingface.co/alarionov/chobomaru-receipt-lora): the receipt-reading add-on (a LoRA adapter).
- [chobomaru-ppocr-onnx](https://huggingface.co/alarionov/chobomaru-ppocr-onnx): the PP-OCR models (unchanged copies of PaddlePaddle's ONNX
  exports).

## Licence

Apache License 2.0, see `LICENSE` and `NOTICE`. Third-party components and data: `THIRD_PARTY_NOTICES.md`.

## Contact

chobomaru@kmgn.ai
