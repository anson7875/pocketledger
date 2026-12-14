import { describe, expect, it } from "vitest";
import worker from "../src/index.js";

function createMockD1() {
  const rows = new Map();
  return {
    rows,
    prepare(sql) {
      const normalized = sql.replace(/\s+/g, " ").trim().toUpperCase();
      return {
        bind(...args) {
          return {
            async run() {
              if (normalized.startsWith("INSERT INTO SHARED_GROUPS")) {
                const [share_id, edit_token_hash, ciphertext, iv, updated_at, expires_at] = args;
                rows.set(share_id, {
                  share_id,
                  edit_token_hash,
                  ciphertext,
                  iv,
                  version: 1,
                  updated_at,
                  expires_at,
                });
              } else if (normalized.startsWith("UPDATE SHARED_GROUPS")) {
                const [ciphertext, iv, version, updated_at, expires_at, share_id] = args;
                const existing = rows.get(share_id);
                if (existing) {
                  rows.set(share_id, {
                    ...existing,
                    ciphertext,
                    iv,
                    version,
                    updated_at,
                    expires_at,
                  });
                }
              } else if (normalized.startsWith("DELETE FROM SHARED_GROUPS")) {
                rows.delete(args[0]);
              }
              return { success: true };
            },
            async first() {
              if (normalized.includes("FROM SHARED_GROUPS WHERE SHARE_ID =")) {
                return rows.get(args[0]) ?? null;
              }
              return null;
            },
          };
        },
      };
    },
  };
}

function toBase64Url(bytes) {
  return Buffer.from(bytes).toString("base64url");
}

function fromBase64Url(str) {
  return new Uint8Array(Buffer.from(str, "base64url"));
}

async function encryptSnapshot(snapshot) {
  const keyBytes = crypto.getRandomValues(new Uint8Array(32));
  const ivBytes = crypto.getRandomValues(new Uint8Array(12));
  const cryptoKey = await crypto.subtle.importKey("raw", keyBytes, { name: "AES-GCM" }, false, [
    "encrypt",
  ]);
  const plainBytes = new TextEncoder().encode(JSON.stringify(snapshot));
  const cipherBuf = await crypto.subtle.encrypt({ name: "AES-GCM", iv: ivBytes }, cryptoKey, plainBytes);
  return {
    key: toBase64Url(keyBytes),
    iv: toBase64Url(ivBytes),
    ciphertext: toBase64Url(new Uint8Array(cipherBuf)),
  };
}

describe("PocketLedger share_worker", () => {
  it("supports health, E2EE create/get/update/delete, host-only token guard, and viewer HTML", async () => {
    const db = createMockD1();
    const env = { DB: db };

    const healthResp = await worker.fetch(new Request("https://share.test/health"), env);
    expect(healthResp.status).toBe(200);
    expect(await healthResp.json()).toEqual({ ok: true });

    const sampleSnapshot = {
      snapshot_version: 1,
      group_name: "東京賞楓之旅",
      currency: "HKD",
      members: [
        { id: 1, name: "Anson", is_host: true },
        { id: 2, name: "小明", is_host: false },
      ],
      expenses: [
        {
          sync_uuid: "uuid-1",
          payer_member_id: 1,
          description: "一蘭拉麵",
          total_amount: "300.00",
          currency: "HKD",
          split_mode: "equal",
          rounding_mode: "integer",
          occurred_on: "2026-12-09",
          splits: [
            { member_id: 1, share_amount: "150.00" },
            { member_id: 2, share_amount: "150.00" },
          ],
        },
      ],
      settlements: [],
    };

    const encrypted = await encryptSnapshot(sampleSnapshot);
    const createResp = await worker.fetch(
      new Request("https://share.test/api/shares", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          ciphertext: encrypted.ciphertext,
          iv: encrypted.iv,
          expires_in_days: 30,
        }),
      }),
      env,
    );
    expect(createResp.status).toBe(201);
    const created = await createResp.json();
    expect(created.share_id).toBeTruthy();
    expect(created.edit_token).toBeTruthy();
    expect(created.version).toBe(1);
    expect(created.expires_at).toBeTruthy();

    // Stored row must hold only hash & ciphertext (never plaintext group name or edit_token)
    const stored = db.rows.get(created.share_id);
    expect(stored.edit_token_hash).not.toBe(created.edit_token);
    expect(JSON.stringify(stored)).not.toContain("東京賞楓之旅");

    // Viewer HTML page renders cleanly
    const viewerResp = await worker.fetch(new Request(`https://share.test/s/${created.share_id}`), env);
    expect(viewerResp.status).toBe(200);
    const html = await viewerResp.text();
    expect(html).toContain("我是誰？");
    expect(html).toContain("pocketledger://share?url=");
    expect(html).toContain("瀏覽器安全限制：需要 HTTPS 或 localhost");

    // Wrong token cannot PUT or DELETE
    const badPutResp = await worker.fetch(
      new Request(`https://share.test/api/shares/${created.share_id}`, {
        method: "PUT",
        headers: { "Content-Type": "application/json", "X-Edit-Token": "wrong-token" },
        body: JSON.stringify({ ciphertext: encrypted.ciphertext, iv: encrypted.iv }),
      }),
      env,
    );
    expect(badPutResp.status).toBe(403);

    // Valid token updates snapshot & bumps version
    const updatedEnc = await encryptSnapshot({ ...sampleSnapshot, group_name: "大阪之旅" });
    const putResp = await worker.fetch(
      new Request(`https://share.test/api/shares/${created.share_id}`, {
        method: "PUT",
        headers: { "Content-Type": "application/json", "X-Edit-Token": created.edit_token },
        body: JSON.stringify({ ciphertext: updatedEnc.ciphertext, iv: updatedEnc.iv }),
      }),
      env,
    );
    expect(putResp.status).toBe(200);
    expect((await putResp.json()).version).toBe(2);

    // Friend fetches and decrypts ciphertext locally
    const getResp = await worker.fetch(
      new Request(`https://share.test/api/shares/${created.share_id}`),
      env,
    );
    expect(getResp.status).toBe(200);
    const fetched = await getResp.json();
    const cryptoKey = await crypto.subtle.importKey(
      "raw",
      fromBase64Url(updatedEnc.key),
      { name: "AES-GCM" },
      false,
      ["decrypt"],
    );
    const decryptedBuf = await crypto.subtle.decrypt(
      { name: "AES-GCM", iv: fromBase64Url(fetched.iv) },
      cryptoKey,
      fromBase64Url(fetched.ciphertext),
    );
    const decrypted = JSON.parse(new TextDecoder().decode(decryptedBuf));
    expect(decrypted.group_name).toBe("大阪之旅");

    // Host revokes link -> subsequent GET returns 404
    const delResp = await worker.fetch(
      new Request(`https://share.test/api/shares/${created.share_id}`, {
        method: "DELETE",
        headers: { "X-Edit-Token": created.edit_token },
      }),
      env,
    );
    expect(delResp.status).toBe(200);
    const afterDelResp = await worker.fetch(
      new Request(`https://share.test/api/shares/${created.share_id}`),
      env,
    );
    expect(afterDelResp.status).toBe(404);
  });

  it("rejects oversized ciphertext payloads with 413 and expires TTL rows with 404", async () => {
    const db = createMockD1();
    const env = { DB: db };

    const hugeResp = await worker.fetch(
      new Request("https://share.test/api/shares", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          ciphertext: "A".repeat(256 * 1024 + 10),
          iv: "AAAAAAAAAAAA",
        }),
      }),
      env,
    );
    expect(hugeResp.status).toBe(413);

    db.rows.set("expired12345", {
      share_id: "expired12345",
      edit_token_hash: "hash",
      ciphertext: "AAAA",
      iv: "BBBB",
      version: 1,
      updated_at: "2020-01-01T00:00:00.000Z",
      expires_at: "2020-01-02T00:00:00.000Z",
    });
    const expResp = await worker.fetch(new Request("https://share.test/api/shares/expired12345"), env);
    expect(expResp.status).toBe(404);
    expect(db.rows.has("expired12345")).toBe(false);
  });

  it("decrypts Dart cryptography fixed AES-256-GCM vector identically", async () => {
    const keyBytes = new Uint8Array(Array.from({ length: 32 }, (_, i) => i + 1));
    const ivBytes = fromBase64Url("CgsMDQ4PEBESExQV");
    const cipherBytes = fromBase64Url(
      "Ctl-Ngj96ooBf_DQp2GcuOwuIUEf0CLLlgk9PomYIU43TeI669HjUBxzr_eEIXomCiP0oVvwFYyQ",
    );
    const cryptoKey = await crypto.subtle.importKey("raw", keyBytes, { name: "AES-GCM" }, false, [
      "decrypt",
    ]);
    const plainBuf = await crypto.subtle.decrypt(
      { name: "AES-GCM", iv: ivBytes },
      cryptoKey,
      cipherBytes,
    );
    expect(JSON.parse(new TextDecoder().decode(plainBuf))).toEqual({
      hello: "pocketledger",
      amount: "88.50",
    });
  });

  it("supports multi-currency snapshots with zero-CDN viewer and BigInt settlements parity", async () => {
    const db = createMockD1();
    const env = { DB: db };

    const tokyoSnapshot = {
      snapshot_version: 1,
      group_name: "東京之旅",
      currency: "HKD",
      members: [
        { id: 1, name: "我", is_host: true },
        { id: 2, name: "阿明", is_host: false },
        { id: 3, name: "嘉欣", is_host: false },
      ],
      expenses: [
        {
          sync_uuid: "uuid-flight",
          payer_member_id: 1,
          description: "東京機票",
          total_amount: "3000.00",
          currency: "HKD",
          fx_rate: "1.000000",
          group_amount: "3000.00",
          original_total_amount: "3000.00",
          split_mode: "equal",
          rounding_mode: "integer",
          occurred_on: "2026-12-10",
          splits: [
            { member_id: 1, share_amount: "1000.00" },
            { member_id: 2, share_amount: "1000.00" },
            { member_id: 3, share_amount: "1000.00" },
          ],
        },
        {
          sync_uuid: "uuid-dinner",
          payer_member_id: 2,
          description: "銀座燒肉",
          total_amount: "624.00",
          currency: "JPY",
          fx_rate: "0.052000",
          group_amount: "624.00",
          original_total_amount: "12000.00",
          split_mode: "exact",
          rounding_mode: "integer",
          occurred_on: "2026-12-10",
          splits: [
            { member_id: 1, share_amount: "260.00", original_share_amount: "5000.00" },
            { member_id: 2, share_amount: "208.00", original_share_amount: "4000.00" },
            { member_id: 3, share_amount: "156.00", original_share_amount: "3000.00" },
          ],
        },
        {
          sync_uuid: "uuid-esim",
          payer_member_id: 3,
          description: "日本 eSIM 卡",
          total_amount: "315.00",
          currency: "USD",
          fx_rate: "7.875000",
          group_amount: "315.00",
          original_total_amount: "40.00",
          split_mode: "equal",
          rounding_mode: "integer",
          occurred_on: "2026-12-10",
          splits: [
            { member_id: 1, share_amount: "105.00", original_share_amount: "13.34" },
            { member_id: 2, share_amount: "105.00", original_share_amount: "13.33" },
            { member_id: 3, share_amount: "105.00", original_share_amount: "13.33" },
          ],
        },
      ],
      settlements: [],
    };

    const encrypted = await encryptSnapshot(tokyoSnapshot);
    const createResp = await worker.fetch(
      new Request("https://share.test/api/shares", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ ciphertext: encrypted.ciphertext, iv: encrypted.iv }),
      }),
      env,
    );
    expect(createResp.status).toBe(201);
    const created = await createResp.json();

    // Zero-knowledge D1 storage
    const stored = db.rows.get(created.share_id);
    expect(JSON.stringify(stored)).not.toContain("銀座燒肉");
    expect(JSON.stringify(stored)).not.toContain("12000.00");

    // Viewer HTML stays Zero-CDN and includes multi-currency rendering helpers
    const viewerResp = await worker.fetch(new Request(`https://share.test/s/${created.share_id}`), env);
    expect(viewerResp.status).toBe(200);
    const html = await viewerResp.text();
    expect(html).not.toMatch(/(?:src|href)=["']https?:\/\//i);
    expect(html).toContain("fx-badge");
    expect(html).toContain("getExpenseGroupCents");
    expect(html).toContain("original_total_amount");
    expect(html).toContain("original_share_amount");

    // Execute the pure functions embedded in the viewer script on both multi-currency & legacy payloads
    const scriptStart = html.indexOf("function escapeHtml(");
    const scriptEnd = html.indexOf("function renderSnapshot()");
    expect(scriptStart).toBeGreaterThan(0);
    expect(scriptEnd).toBeGreaterThan(scriptStart);
    const fnCode = html.slice(scriptStart, scriptEnd);
    const evalViewer = new Function(
      `${fnCode}; return { computeSettlements, buildSummaryText, getExpenseGroupCents, formatCents };`,
    );
    const helpers = evalViewer();

    const computed = helpers.computeSettlements(tokyoSnapshot);
    expect(computed.totalSpent).toBe(393900n);
    expect(computed.balances.get(1)).toBe(163500n);
    expect(computed.balances.get(2)).toBe(-68900n);
    expect(computed.balances.get(3)).toBe(-94600n);
    expect(computed.transfers).toEqual([
      { fromId: 3, fromName: "嘉欣", toId: 1, toName: "我", amount: 94600n },
      { fromId: 2, fromName: "阿明", toId: 1, toName: "我", amount: 68900n },
    ]);
    const summary = helpers.buildSummaryText(tokyoSnapshot, computed);
    expect(summary).toContain("HK$ 3,939.00");
    expect(summary).toContain("嘉欣 → 我：HK$ 946.00");

    // Legacy single-currency snapshot compatibility
    const legacySnapshot = {
      snapshot_version: 1,
      group_name: "舊版群組",
      currency: "HKD",
      members: [
        { id: 1, name: "Anson", is_host: true },
        { id: 2, name: "小明", is_host: false },
      ],
      expenses: [
        {
          sync_uuid: "legacy-1",
          payer_member_id: 1,
          description: "午餐",
          total_amount: "100.00",
          currency: "HKD",
          split_mode: "equal",
          rounding_mode: "integer",
          occurred_on: "2026-12-01",
          splits: [
            { member_id: 1, share_amount: "50.00" },
            { member_id: 2, share_amount: "50.00" },
          ],
        },
      ],
      settlements: [],
    };
    const legacyComputed = helpers.computeSettlements(legacySnapshot);
    expect(legacyComputed.totalSpent).toBe(10000n);
    expect(legacyComputed.transfers).toEqual([
      { fromId: 2, fromName: "小明", toId: 1, toName: "Anson", amount: 5000n },
    ]);
  });
});
