import { renderShareViewerHtml } from "./viewer_html.js";

const MAX_CIPHERTEXT_CHARS = 256 * 1024;
const MAX_IV_CHARS = 64;
const BASE64URL_RE = /^[A-Za-z0-9_-]+$/;
const SHARE_ID_RE = /^[A-Za-z0-9_-]{8,32}$/;

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, X-Edit-Token",
};

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      ...CORS_HEADERS,
    },
  });
}

function toBase64Url(bytes) {
  let bin = "";
  for (let i = 0; i < bytes.length; i += 1) {
    bin += String.fromCharCode(bytes[i]);
  }
  return btoa(bin).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

function randomBase64Url(byteLength) {
  const bytes = new Uint8Array(byteLength);
  crypto.getRandomValues(bytes);
  return toBase64Url(bytes);
}

async function sha256Base64Url(text) {
  const data = new TextEncoder().encode(text);
  const digest = await crypto.subtle.digest("SHA-256", data);
  return toBase64Url(new Uint8Array(digest));
}

function timingSafeEqualString(a, b) {
  if (typeof a !== "string" || typeof b !== "string" || a.length !== b.length) {
    return false;
  }
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function computeExpiresAt(expiresInDays, existingExpiresAt = undefined) {
  if (expiresInDays === undefined) {
    return existingExpiresAt ?? null;
  }
  if (expiresInDays === null) {
    return null;
  }
  if (
    typeof expiresInDays !== "number" ||
    !Number.isInteger(expiresInDays) ||
    expiresInDays < 1 ||
    expiresInDays > 3650
  ) {
    throw new Error("expires_in_days 必須為 1 到 3650 之間的整數或 null。");
  }
  const expiresMs = Date.now() + expiresInDays * 86_400_000;
  return new Date(expiresMs).toISOString();
}

function validateCipherPayload(body) {
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    return { ok: false, status: 400, error: "JSON 格式無效。" };
  }
  const { ciphertext, iv } = body;
  if (typeof ciphertext !== "string" || ciphertext.length === 0 || !BASE64URL_RE.test(ciphertext)) {
    return { ok: false, status: 400, error: "ciphertext 格式無效。" };
  }
  if (ciphertext.length > MAX_CIPHERTEXT_CHARS) {
    return { ok: false, status: 413, error: "群組資料過大，超過 256 KB 上限。" };
  }
  if (typeof iv !== "string" || iv.length === 0 || iv.length > MAX_IV_CHARS || !BASE64URL_RE.test(iv)) {
    return { ok: false, status: 400, error: "iv 格式無效。" };
  }
  return { ok: true };
}

function isExpired(expiresAt) {
  if (!expiresAt) return false;
  return Date.parse(expiresAt) <= Date.now();
}

async function parseJsonBody(request) {
  try {
    return await request.json();
  } catch {
    return null;
  }
}

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";

    if (request.method === "GET" && path === "/health") {
      return jsonResponse({ ok: true });
    }

    if (request.method === "GET" && path === "/") {
      return new Response(
        '<!DOCTYPE html><html lang="zh-Hant"><head><meta charset="utf-8"><title>PocketLedger Share</title></head><body style="font-family:sans-serif;padding:24px"><h1>PocketLedger 端對端加密唯讀分享服務</h1><p>請透過分享連結 <code>/s/&lt;shareId&gt;#k=&lt;key&gt;</code> 開啟群組。</p></body></html>',
        { status: 200, headers: { "Content-Type": "text/html; charset=utf-8" } },
      );
    }

    const viewerMatch = /^\/s\/([^/]+)$/.exec(path);
    if (request.method === "GET" && viewerMatch) {
      const shareId = decodeURIComponent(viewerMatch[1]);
      if (!SHARE_ID_RE.test(shareId)) {
        return new Response("連結格式無效", { status: 400 });
      }
      return new Response(renderShareViewerHtml(shareId), {
        status: 200,
        headers: {
          "Content-Type": "text/html; charset=utf-8",
          "Cache-Control": "no-store",
        },
      });
    }

    if (request.method === "POST" && path === "/api/shares") {
      const body = await parseJsonBody(request);
      const valid = validateCipherPayload(body);
      if (!valid.ok) {
        return jsonResponse({ error: valid.error }, valid.status);
      }

      let expiresAt = null;
      try {
        expiresAt = computeExpiresAt(body.expires_in_days);
      } catch (err) {
        return jsonResponse({ error: err.message }, 400);
      }

      const shareId = randomBase64Url(12);
      const editToken = randomBase64Url(32);
      const editTokenHash = await sha256Base64Url(editToken);
      const nowIso = new Date().toISOString();

      await env.DB.prepare(
        `INSERT INTO shared_groups
          (share_id, edit_token_hash, ciphertext, iv, version, updated_at, expires_at)
         VALUES (?1, ?2, ?3, ?4, 1, ?5, ?6)`,
      )
        .bind(shareId, editTokenHash, body.ciphertext, body.iv, nowIso, expiresAt)
        .run();

      return jsonResponse(
        {
          share_id: shareId,
          edit_token: editToken,
          version: 1,
          updated_at: nowIso,
          expires_at: expiresAt,
        },
        201,
      );
    }

    const apiMatch = /^\/api\/shares\/([^/]+)$/.exec(path);
    if (apiMatch) {
      const shareId = decodeURIComponent(apiMatch[1]);
      if (!SHARE_ID_RE.test(shareId)) {
        return jsonResponse({ error: "share_id 格式無效。" }, 400);
      }

      const row = await env.DB.prepare(
        `SELECT share_id, edit_token_hash, ciphertext, iv, version, updated_at, expires_at
         FROM shared_groups WHERE share_id = ?1`,
      )
        .bind(shareId)
        .first();

      if (!row) {
        return jsonResponse({ error: "找不到此分享連結。" }, 404);
      }
      if (isExpired(row.expires_at)) {
        await env.DB.prepare("DELETE FROM shared_groups WHERE share_id = ?1").bind(shareId).run();
        return jsonResponse({ error: "此分享連結已過期。" }, 404);
      }

      if (request.method === "GET") {
        return jsonResponse({
          share_id: row.share_id,
          ciphertext: row.ciphertext,
          iv: row.iv,
          version: row.version,
          updated_at: row.updated_at,
          expires_at: row.expires_at,
        });
      }

      const editToken = request.headers.get("X-Edit-Token") || "";
      if (!editToken) {
        return jsonResponse({ error: "缺少 X-Edit-Token 驗證權杖。" }, 403);
      }
      const presentedHash = await sha256Base64Url(editToken);
      if (!timingSafeEqualString(presentedHash, row.edit_token_hash)) {
        return jsonResponse({ error: "更新權杖無效，僅限群主本人修改。" }, 403);
      }

      if (request.method === "DELETE") {
        await env.DB.prepare("DELETE FROM shared_groups WHERE share_id = ?1").bind(shareId).run();
        return jsonResponse({ deleted: true });
      }

      if (request.method === "PUT") {
        const body = await parseJsonBody(request);
        const valid = validateCipherPayload(body);
        if (!valid.ok) {
          return jsonResponse({ error: valid.error }, valid.status);
        }
        let nextExpiresAt;
        try {
          nextExpiresAt = computeExpiresAt(body.expires_in_days, row.expires_at);
        } catch (err) {
          return jsonResponse({ error: err.message }, 400);
        }

        const nextVersion = Number(row.version) + 1;
        const nowIso = new Date().toISOString();
        await env.DB.prepare(
          `UPDATE shared_groups
           SET ciphertext = ?1, iv = ?2, version = ?3, updated_at = ?4, expires_at = ?5
           WHERE share_id = ?6`,
        )
          .bind(body.ciphertext, body.iv, nextVersion, nowIso, nextExpiresAt, shareId)
          .run();

        return jsonResponse({
          share_id: shareId,
          version: nextVersion,
          updated_at: nowIso,
          expires_at: nextExpiresAt,
        });
      }
    }

    return jsonResponse({ error: "Not found" }, 404);
  },
};
