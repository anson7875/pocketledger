# PocketLedger Zero-Knowledge Share Worker (`share_worker/`)

託管於 **Cloudflare Workers + D1** 的端對端加密唯讀分帳分享後端與網頁檢視器。
伺服器只存放 AES-256-GCM 密文、`iv` 與 `SHA-256(edit_token)`；解密金鑰僅存在網址 `#k=` 片段中。

## 1. 本地開發與測試（免 Cloudflare 帳號）

```powershell
cd share_worker
npm install
npm test

# 初始化本地 D1 並於 0.0.0.0:8787（同時支援 localhost 與區網 IP）啟動本機測試伺服器
npx wrangler d1 migrations apply pocketledger-shares --local
npm run dev
```

- **Android Studio 官方模擬器（AVD）**：App 預設分享伺服器網址 `http://10.0.2.2:8787` 可直接對應電腦的 `localhost:8787`。
- **第三方模擬器（如雷電模擬器 LDPlayer、MuMu、BlueStacks）或區網實機**：請將電腦的區網 IPv4 位址填入 App「設定 → 唯讀分享伺服器」（例如 `http://192.168.x.x:8787`）；若 Windows 防火牆跳出詢問，請允許 `workerd` / `8787` 埠通過私人網路。

## 2. 部署到你自己的 Cloudflare 帳號

1. 登入 Cloudflare：
   ```powershell
   npx wrangler login
   ```
2. 建立 D1 資料庫並取得輸出的 `database_id`：
   ```powershell
   npx wrangler d1 create pocketledger-shares
   ```
3. 將取得的 `database_id` 填入 `share_worker/wrangler.toml`。
4. 套用遠端資料庫遷移並部署：
   ```powershell
   npx wrangler d1 migrations apply pocketledger-shares --remote
   npm run deploy
   ```
5. 將部署後的 `https://pocketledger-share.<你的帳號>.workers.dev` 填入 App「設定 → 唯讀分享伺服器」即可使用！
