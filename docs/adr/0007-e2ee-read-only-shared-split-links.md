# 0007. Zero-Knowledge E2EE Host-Only Read-Only Shared Split Links

Date: 2026-12-09
Status: Accepted

## Context

Users want friends on other devices (who may or may not have PocketLedger installed) to view live Split Group expenses and settlement plans from a single persistent link, without creating mandatory cloud accounts, granting address-book permissions, or exposing sensitive personal finance records to third-party servers. Multi-writer group editing also introduces concurrent write conflicts and unauthorized modification risks.

## Decision

1. **Host-Authoritative Single-Writer Model**: Only the Split Group creator (host) can publish or update a cloud-shared group snapshot. Friends receive a fixed read-only link (`/s/<shareId>#k=<key>`) that always reflects the latest snapshot without risking concurrent edits or tampering by other viewers.
2. **Zero-Knowledge End-to-End Encryption (E2EE)**:
   - Before upload, the host device serializes a `snapshot_version: 1` group payload (members, group expenses with stable `sync_uuid`, splits with `Decimal`-formatted money strings, settlement records) and encrypts it locally with **AES-256-GCM** using a random 256-bit symmetric key and 96-bit IV (`ciphertext || 16-byte auth tag`).
   - The decryption key is encoded in the URL `#k=<base64url>` fragment, which browsers and HTTP clients never transmit to the server.
   - The cloud worker (`share_worker/` on Cloudflare Workers + D1) stores only `{ share_id, edit_token_hash (SHA-256), ciphertext, iv, version, updated_at, expires_at }`. Cloud administrators cannot inspect group names, member names, descriptions, or amounts.
3. **Host-Only Update & Revocation Control**: Creating a share generates a 256-bit `edit_token` stored solely in the host's local SQLite `group_share_links` table; only its SHA-256 hash lives in D1. Hosts can pause/revoke (delete cloud ciphertext), regenerate (create a new `share_id` and key, invalidating old links), or set an optional TTL (permanent, 30 days, or 90 days). Edits made offline mark `pending_sync = true` and push automatically when connectivity resumes.
4. **Zero-CDN Web Viewer + App Read-Only Subscription**:
   - The Cloudflare Worker serves `/s/:shareId`, a self-contained Traditional Chinese Bento viewer that decrypts the ciphertext client-side via native `crypto.subtle`, computes balances and minimal settlements using integer `BigInt` cents (never binary float), provides a "Who am I?" (`我是誰？`) perspective filter, and offers a `pocketledger://share?url=...` handoff button.
   - Friends using the PocketLedger mobile app can subscribe read-only via deep link, pasted link, or QR code scan, claim their member identity, and optionally enable automatic ADR-0001 **Synced Personal Share** (`[分帳]`) reconciliation keyed idempotently by `source_shared_expense_key = <share_id>:<sync_uuid>`.
5. **Privacy & v1 JSON Backup Boundary**: Personal accounts, non-shared transactions, receipt scans, budgets, recurring rules, and exchange rates never leave the device. Version 1 JSON backups (`schema_version: 1`) remain 100% compatible with desktop PocketLedger and explicitly exclude host `edit_token`s, decryption keys, and read-only subscriptions so exported backup files cannot leak host write authority.

## Consequences

- No user accounts, passwords, OAuth providers, or `READ_CONTACTS` permissions are required for cross-device split-group sharing.
- Cloud compromise or subpoena exposes only opaque AES-256-GCM ciphertext and SHA-256 hashes.
- Re-keying or restoring from a v1 JSON backup requires the host to re-enable sharing if they want a new cloud link, preserving strict key hygiene.
