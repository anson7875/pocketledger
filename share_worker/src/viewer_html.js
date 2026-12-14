/**
 * Self-contained, zero-CDN Traditional Chinese Bento Web Viewer for
 * zero-knowledge E2EE shared PocketLedger split groups.
 */
export function renderShareViewerHtml(shareId) {
  const safeShareIdJson = JSON.stringify(String(shareId || ""));
  return `<!DOCTYPE html>
<html lang="zh-Hant">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>PocketLedger · 端對端加密分帳檢視</title>
  <style>
    :root {
      color-scheme: light dark;
      --bg: #eef2f9;
      --surface: #ffffff;
      --surface-soft: #f4f6fb;
      --border: #d1d9e6;
      --text: #131b2e;
      --muted: #4b5563;
      --emerald: #065f46;
      --emerald-soft: #d1fae5;
      --income: #059669;
      --expense: #e11d48;
      --expense-soft: #ffe4e6;
      --radius: 20px;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #0b0f14;
        --surface: #131922;
        --surface-soft: #1c2430;
        --border: #1f2937;
        --text: #f8fafc;
        --muted: #94a3b8;
        --emerald: #34d399;
        --emerald-soft: rgba(16, 185, 129, 0.16);
        --income: #34d399;
        --expense: #fb7185;
        --expense-soft: rgba(251, 113, 133, 0.15);
      }
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      padding: 16px;
      background: var(--bg);
      color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang TC", "Microsoft JhengHei", sans-serif;
      line-height: 1.5;
    }
    .wrap {
      max-width: 680px;
      margin: 0 auto 48px;
      display: grid;
      gap: 12px;
    }
    .hero {
      border-radius: var(--radius);
      padding: 20px;
      color: #ffffff;
      background: linear-gradient(135deg, #1e1b4b, #13384a, #065f46);
    }
    .hero-top {
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 8px;
      flex-wrap: wrap;
    }
    .badge {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      padding: 4px 10px;
      border-radius: 999px;
      font-size: 12px;
      font-weight: 700;
      background: rgba(255, 255, 255, 0.16);
      color: #ffffff;
    }
    .hero h1 {
      margin: 10px 0 4px;
      font-size: 24px;
      font-weight: 800;
    }
    .hero-meta {
      font-size: 13px;
      opacity: 0.88;
    }
    .actions {
      display: flex;
      flex-wrap: wrap;
      gap: 8px;
      margin-top: 14px;
    }
    .btn {
      appearance: none;
      border: 1px solid rgba(255, 255, 255, 0.25);
      background: rgba(255, 255, 255, 0.14);
      color: #ffffff;
      padding: 9px 14px;
      border-radius: 12px;
      font-size: 13px;
      font-weight: 700;
      text-decoration: none;
      cursor: pointer;
    }
    .btn-primary {
      background: #ffffff;
      color: #065f46;
      border-color: #ffffff;
    }
    .card {
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: var(--radius);
      padding: 16px;
    }
    .card-header {
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 8px;
      flex-wrap: wrap;
      margin-bottom: 10px;
    }
    .card-title {
      font-size: 15px;
      font-weight: 800;
      margin: 0;
    }
    .pill-row {
      display: flex;
      flex-wrap: wrap;
      gap: 8px;
    }
    .pill {
      appearance: none;
      border: 1px solid var(--border);
      background: var(--surface-soft);
      color: var(--text);
      padding: 6px 12px;
      border-radius: 999px;
      font-size: 13px;
      font-weight: 700;
      cursor: pointer;
    }
    .pill.active {
      background: var(--emerald);
      border-color: var(--emerald);
      color: #ffffff;
    }
    .row {
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 10px;
      padding: 8px 0;
      border-bottom: 1px solid var(--border);
    }
    .row:last-child { border-bottom: none; }
    .row.highlight {
      background: var(--emerald-soft);
      margin: 0 -8px;
      padding: 8px;
      border-radius: 12px;
      border-bottom-color: transparent;
    }
    .muted {
      font-size: 12px;
      color: var(--muted);
    }
    .amt {
      font-variant-numeric: tabular-nums;
      font-weight: 800;
      white-space: nowrap;
    }
    .amt-col {
      text-align: right;
      flex-shrink: 0;
    }
    .amt-sub {
      font-size: 11px;
      font-weight: 700;
      color: var(--emerald);
      font-variant-numeric: tabular-nums;
      white-space: nowrap;
    }
    .fx-badge {
      display: inline-block;
      margin-left: 6px;
      padding: 1px 6px;
      border-radius: 6px;
      font-size: 10px;
      font-weight: 700;
      background: var(--emerald-soft);
      color: var(--emerald);
      vertical-align: middle;
    }
    .pos { color: var(--income); }
    .neg { color: var(--expense); }
    .outline-btn {
      appearance: none;
      border: 1px solid var(--border);
      background: var(--surface-soft);
      color: var(--text);
      padding: 6px 12px;
      border-radius: 10px;
      font-size: 12px;
      font-weight: 700;
      cursor: pointer;
    }
    .error-box {
      background: var(--expense-soft);
      border: 1px solid var(--expense);
      color: var(--text);
      border-radius: var(--radius);
      padding: 20px;
    }
    .toast {
      position: fixed;
      bottom: 20px;
      left: 50%;
      transform: translateX(-50%);
      background: #131b2e;
      color: #ffffff;
      padding: 10px 16px;
      border-radius: 999px;
      font-size: 13px;
      font-weight: 700;
      display: none;
      z-index: 50;
    }
  </style>
</head>
<body>
  <div class="wrap" id="app">
    <div class="card">正在瀏覽器本機解密群組資料⋯⋯</div>
  </div>
  <div class="toast" id="toast"></div>

  <script>
    const SHARE_ID = ${safeShareIdJson};
    let activeMemberId = null;
    let decodedSnapshot = null;
    let remoteMeta = null;

    function escapeHtml(text) {
      return String(text ?? "")
        .replaceAll("&", "&amp;")
        .replaceAll("<", "&lt;")
        .replaceAll(">", "&gt;")
        .replaceAll('"', "&quot;")
        .replaceAll("'", "&#39;");
    }

    function showToast(msg) {
      const el = document.getElementById("toast");
      el.textContent = msg;
      el.style.display = "block";
      setTimeout(() => { el.style.display = "none"; }, 2200);
    }

    function fromBase64Url(input) {
      const norm = input.replaceAll("-", "+").replaceAll("_", "/");
      const pad = norm.length % 4 === 0 ? "" : "=".repeat(4 - (norm.length % 4));
      const bin = atob(norm + pad);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i += 1) {
        bytes[i] = bin.charCodeAt(i);
      }
      return bytes;
    }

    function parseCents(raw) {
      const str = String(raw).trim();
      const match = /^(-?)(\\d+)(?:\\.(\\d+))?$/.exec(str);
      if (!match) {
        throw new Error("金額格式無效: " + str);
      }
      const sign = match[1] === "-" ? -1n : 1n;
      const whole = BigInt(match[2]);
      const fracRaw = (match[3] || "").padEnd(2, "0").slice(0, 2);
      const frac = BigInt(fracRaw);
      return sign * (whole * 100n + frac);
    }

    function formatCents(cents, currency) {
      const neg = cents < 0n;
      const abs = neg ? -cents : cents;
      const whole = abs / 100n;
      const frac = (abs % 100n).toString().padStart(2, "0");
      const withCommas = whole.toString().replace(/\\B(?=(\\d{3})+(?!\\d))/g, ",");
      const prefix = currency === "HKD" ? "HK$ " : escapeHtml(currency) + " ";
      return (neg ? "-" : "") + prefix + withCommas + "." + frac;
    }

    function getExpenseGroupCents(exp) {
      return parseCents(exp.group_amount != null ? exp.group_amount : exp.total_amount);
    }

    function computeSettlements(snapshot) {
      const balances = new Map();
      const names = new Map();
      for (const m of snapshot.members || []) {
        balances.set(m.id, 0n);
        names.set(m.id, m.name);
      }
      let totalSpent = 0n;
      for (const exp of snapshot.expenses || []) {
        const total = getExpenseGroupCents(exp);
        totalSpent += total;
        balances.set(exp.payer_member_id, (balances.get(exp.payer_member_id) ?? 0n) + total);
        for (const sp of exp.splits || []) {
          const share = parseCents(sp.share_amount);
          balances.set(sp.member_id, (balances.get(sp.member_id) ?? 0n) - share);
        }
      }
      for (const st of snapshot.settlements || []) {
        const amt = parseCents(st.amount);
        balances.set(st.from_member_id, (balances.get(st.from_member_id) ?? 0n) + amt);
        balances.set(st.to_member_id, (balances.get(st.to_member_id) ?? 0n) - amt);
      }

      const creditors = [];
      const debtors = [];
      for (const m of snapshot.members || []) {
        const net = balances.get(m.id) ?? 0n;
        if (net > 0n) creditors.push({ id: m.id, name: m.name, rem: net });
        if (net < 0n) debtors.push({ id: m.id, name: m.name, rem: -net });
      }
      const sortFn = (a, b) => (a.rem !== b.rem ? (b.rem > a.rem ? 1 : -1) : a.id - b.id);
      creditors.sort(sortFn);
      debtors.sort(sortFn);

      const transfers = [];
      let ci = 0;
      let di = 0;
      while (ci < creditors.length && di < debtors.length) {
        const cr = creditors[ci];
        const db = debtors[di];
        const amt = cr.rem < db.rem ? cr.rem : db.rem;
        if (amt > 0n) {
          transfers.push({
            fromId: db.id,
            fromName: db.name,
            toId: cr.id,
            toName: cr.name,
            amount: amt,
          });
        }
        cr.rem -= amt;
        db.rem -= amt;
        if (cr.rem === 0n) ci += 1;
        if (db.rem === 0n) di += 1;
      }

      return { balances, names, totalSpent, transfers };
    }

    function splitModeLabel(mode) {
      if (mode === "exact") return "指定金額";
      if (mode === "shares") return "按份數";
      return "均分";
    }

    function buildSummaryText(snapshot, computed) {
      const lines = [
        "【" + snapshot.group_name + "】分帳結算（" + snapshot.currency + "）",
        "總消費：" + formatCents(computed.totalSpent, snapshot.currency),
        "",
        "結算建議：",
      ];
      if (computed.transfers.length === 0) {
        lines.push("目前所有成員已結清！");
      } else {
        for (const tr of computed.transfers) {
          lines.push("• " + tr.fromName + " → " + tr.toName + "：" + formatCents(tr.amount, snapshot.currency));
        }
      }
      return lines.join("\\n");
    }

    function renderSnapshot() {
      const snap = decodedSnapshot;
      const computed = computeSettlements(snap);
      const deepLink = "pocketledger://share?url=" + encodeURIComponent(window.location.href);
      const updatedLabel = remoteMeta && remoteMeta.updated_at
        ? new Date(remoteMeta.updated_at).toLocaleString("zh-HK")
        : "";

      const memberPills = [
        '<button class="pill ' + (activeMemberId === null ? "active" : "") + '" data-member="">全部成員</button>',
        ...(snap.members || []).map((m) =>
          '<button class="pill ' + (activeMemberId === m.id ? "active" : "") + '" data-member="' + m.id + '">' + escapeHtml(m.name) + "</button>"
        ),
      ].join("");

      const balancesHtml = (snap.members || []).map((m) => {
        const net = computed.balances.get(m.id) ?? 0n;
        const hl = activeMemberId === m.id ? " highlight" : "";
        const label = net > 0n
          ? "應收 " + formatCents(net, snap.currency)
          : net < 0n
            ? "應付 " + formatCents(-net, snap.currency)
            : "已結清";
        const cls = net > 0n ? "pos" : net < 0n ? "neg" : "muted";
        return '<div class="row' + hl + '"><span><strong>' + escapeHtml(m.name) + '</strong></span><span class="amt ' + cls + '">' + label + "</span></div>";
      }).join("");

      const relevantTransfers = activeMemberId === null
        ? computed.transfers
        : computed.transfers.filter((t) => t.fromId === activeMemberId || t.toId === activeMemberId);

      const transfersHtml = relevantTransfers.length === 0
        ? '<div class="muted">' + (computed.transfers.length === 0 ? "目前所有成員已結清！" : "你目前沒有待還款或待收款項目。") + "</div>"
        : relevantTransfers.map((tr) =>
            '<div class="row"><span><strong>' + escapeHtml(tr.fromName) + "</strong> → <strong>" + escapeHtml(tr.toName) + '</strong></span><span class="amt">' + formatCents(tr.amount, snap.currency) + "</span></div>"
          ).join("");

      const expensesHtml = (snap.expenses || []).length === 0
        ? '<div class="muted">尚無群組消費紀錄。</div>'
        : (snap.expenses || []).map((exp) => {
            const payerName = computed.names.get(exp.payer_member_id) || "成員";
            const expCurrency = exp.currency || snap.currency;
            const isForeign = expCurrency !== snap.currency;
            const groupCents = getExpenseGroupCents(exp);
            const origCents = parseCents(
              exp.original_total_amount != null ? exp.original_total_amount : exp.total_amount
            );
            const shares = (exp.splits || []).map((sp) => {
              const memberLabel = escapeHtml(computed.names.get(sp.member_id) || "成員");
              const groupPart = memberLabel + " " + formatCents(parseCents(sp.share_amount), snap.currency);
              if (isForeign && sp.original_share_amount != null) {
                return groupPart + " (" + formatCents(parseCents(sp.original_share_amount), expCurrency) + ")";
              }
              return groupPart;
            }).join(" · ");
            const involved = activeMemberId !== null && (
              exp.payer_member_id === activeMemberId ||
              (exp.splits || []).some((sp) => sp.member_id === activeMemberId)
            );
            const hl = involved ? " highlight" : "";
            const fxBadge = isForeign
              ? '<span class="fx-badge">' + escapeHtml(expCurrency) + " → " + escapeHtml(snap.currency) + "</span>"
              : "";
            const fxMeta = isForeign && exp.fx_rate ? " · @ " + escapeHtml(exp.fx_rate) : "";
            const amtHtml = isForeign
              ? '<div class="amt-col"><div class="amt">' + formatCents(origCents, expCurrency) + '</div><div class="amt-sub">≈ ' + formatCents(groupCents, snap.currency) + "</div></div>"
              : '<div class="amt-col"><div class="amt">' + formatCents(groupCents, snap.currency) + "</div></div>";
            return '<div class="row' + hl + '"><div><div><strong>' + escapeHtml(exp.description) + "</strong>" + fxBadge + '</div><div class="muted">' + escapeHtml(exp.occurred_on) + " · " + escapeHtml(payerName) + " 先付 · " + splitModeLabel(exp.split_mode) + fxMeta + '</div><div class="muted">' + shares + "</div></div>" + amtHtml + "</div>";
          }).join("");

      const settlementsHtml = (snap.settlements || []).length === 0
        ? ""
        : '<div class="card"><div class="card-header"><h2 class="card-title">已登記還款紀錄</h2></div>' +
          (snap.settlements || []).map((st) =>
            '<div class="row"><div><div><strong>' + escapeHtml(computed.names.get(st.from_member_id) || "成員") + " → " + escapeHtml(computed.names.get(st.to_member_id) || "成員") + '</strong></div><div class="muted">' + escapeHtml(st.settled_on) + (st.note ? " · " + escapeHtml(st.note) : "") + '</div></div><div class="amt pos">' + formatCents(parseCents(st.amount), st.currency || snap.currency) + "</div></div>"
          ).join("") +
          "</div>";

      document.getElementById("app").innerHTML =
        '<div class="hero">' +
          '<div class="hero-top">' +
            '<span class="badge">端對端加密 · 唯讀即時檢視</span>' +
            '<span class="badge">v' + (remoteMeta?.version ?? 1) + '</span>' +
          '</div>' +
          '<h1>' + escapeHtml(snap.group_name) + '</h1>' +
          '<div class="hero-meta">群組總消費：<strong>' + formatCents(computed.totalSpent, snap.currency) + '</strong> · ' + (snap.members || []).length + ' 位成員' + (updatedLabel ? " · 更新於 " + escapeHtml(updatedLabel) : "") + '</div>' +
          '<div class="actions">' +
            '<a class="btn btn-primary" href="' + deepLink + '">在 PocketLedger 開啟／唯讀訂閱</a>' +
            '<button class="btn" id="copy-link-btn">複製分享連結</button>' +
          '</div>' +
        '</div>' +
        '<div class="card">' +
          '<div class="card-header"><h2 class="card-title">我是誰？（切換個人視角）</h2></div>' +
          '<div class="pill-row">' + memberPills + '</div>' +
        '</div>' +
        '<div class="card">' +
          '<div class="card-header">' +
            '<h2 class="card-title">淨餘額與最少轉帳結算</h2>' +
            '<button class="outline-btn" id="copy-summary-btn">複製結算文字</button>' +
          '</div>' +
          balancesHtml +
          '<div style="height:10px"></div>' +
          '<div class="muted" style="margin-bottom:4px">最少轉帳建議：</div>' +
          transfersHtml +
        '</div>' +
        '<div class="card">' +
          '<div class="card-header"><h2 class="card-title">群組消費明細 (' + (snap.expenses || []).length + ')</h2></div>' +
          expensesHtml +
        '</div>' +
        settlementsHtml +
        '<div class="muted" style="text-align:center;padding:8px 0">此頁面在您的瀏覽器本機以 AES-256-GCM 解密，金鑰僅存在網址 #k 片段，伺服器無法讀取內容。</div>';

      document.querySelectorAll("[data-member]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const val = btn.getAttribute("data-member");
          activeMemberId = val === "" ? null : Number(val);
          renderSnapshot();
        });
      });

      document.getElementById("copy-link-btn").addEventListener("click", async () => {
        await navigator.clipboard.writeText(window.location.href);
        showToast("已複製唯讀分享連結");
      });

      document.getElementById("copy-summary-btn").addEventListener("click", async () => {
        await navigator.clipboard.writeText(buildSummaryText(snap, computed));
        showToast("已複製結算文字");
      });
    }

    function renderError(title, detail) {
      document.getElementById("app").innerHTML =
        '<div class="error-box"><h2 style="margin:0 0 8px;font-size:18px">' + escapeHtml(title) + '</h2><p style="margin:0;font-size:14px">' + escapeHtml(detail) + "</p></div>";
    }

    async function init() {
      const hash = window.location.hash.startsWith("#") ? window.location.hash.slice(1) : "";
      const params = new URLSearchParams(hash);
      const keyB64 = params.get("k");
      if (!keyB64) {
        renderError("缺少解密金鑰", "此連結缺少網址後段的 #k 解密金鑰，請向群主取得完整分享連結。");
        return;
      }
      const resp = await fetch("/api/shares/" + encodeURIComponent(SHARE_ID), { cache: "no-store" });
      if (resp.status === 404) {
        renderError("連結已停用或過期", "此分帳連結可能已被群主停用、重設為新連結，或已超過有效期限。");
        return;
      }
      if (!resp.ok) {
        renderError("暫時無法載入分帳資料", "伺服器回應狀態碼：" + resp.status);
        return;
      }
      const payload = await resp.json();
      remoteMeta = payload;
      if (!window.crypto || !window.crypto.subtle) {
        renderError(
          "瀏覽器安全限制：需要 HTTPS 或 localhost",
          "瀏覽器的 Web Crypto（AES-256-GCM）僅允許在 HTTPS（部署到 Cloudflare Workers 後會自動提供）或本機 http://localhost / http://127.0.0.1 執行。若你在電腦上測試，請將網址前段改為 http://localhost:8787 即可解密檢視。"
        );
        return;
      }
      try {
        const keyBytes = fromBase64Url(keyB64);
        const ivBytes = fromBase64Url(payload.iv);
        const cipherBytes = fromBase64Url(payload.ciphertext);
        const cryptoKey = await crypto.subtle.importKey("raw", keyBytes, { name: "AES-GCM" }, false, ["decrypt"]);
        const plainBuf = await crypto.subtle.decrypt({ name: "AES-GCM", iv: ivBytes }, cryptoKey, cipherBytes);
        decodedSnapshot = JSON.parse(new TextDecoder().decode(plainBuf));
        renderSnapshot();
      } catch (err) {
        renderError("無法解密此群組資料", "網址金鑰可能不完整或密文已損毀，請確認複製的是完整連結。");
      }
    }

    init().catch((err) => {
      renderError("載入失敗", String(err));
    });
  </script>
</body>
</html>`;
}
