---
status: accepted
---

# Offline In-Memory Receipt OCR and Zero Image Retention

PocketLedger Phase 2 replaces bank/credit card CSV & PDF statement imports with **offline local receipt scanning** (targeted at Hong Kong supermarkets, convenience stores, and everyday retail/dining receipts). Uploaded receipt images are decoded, preprocessed, and OCR-recognized strictly in memory via a pluggable local `OcrEngine` protocol (backed by CPU-only `RapidOCR` supporting Traditional Chinese and English) and discarded immediately—never saved to disk and never transmitted to external cloud AI or OCR APIs. Sensitive numbers matched during parsing (partial card numbers, Octopus numbers, member phones) are masked before presentation or saving, and only normalized merchant, date, amount, and a deterministic `Receipt Fingerprint` (SHA-256) for duplicate warnings may persist when confirmed as a `Transaction`.

## Considered Options

- **Bank/credit card CSV & PDF statement ingestion**: Requires handling highly sensitive financial statements across inconsistent bank formats and offers low daily mobile convenience compared to scanning physical receipts after checkout.
- **External cloud Vision/LLM OCR APIs**: Breaks PocketLedger's zero-external-cloud privacy guarantee and prevents full offline operation.
- **Persisting uploaded receipt photos on disk**: Creates unnecessary PII/data retention liability on local storage.

## Consequences

- Everyday mobile recording drops to taking or choosing a receipt photo (`<input type="file" capture="environment">`) with automated merchant, date, total, item-summary, and `Category` pre-fill, plus one-tap routing to either a personal `Expense` `Transaction` or a `Split Group` `Group Expense`.
- Decoupling OCR behind an `OcrEngine` protocol keeps domain parsing/PII masking fast and deterministic in unit tests while allowing offline CPU `RapidOCR` execution locally and inside Docker.
