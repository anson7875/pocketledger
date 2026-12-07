# PocketLedger Mobile Architecture & Roadmap

PocketLedger 手機版（`mobile/`）延續 Python 版的核心護欄與領域模型，打造可於 Android 與 iOS 獨立離線執行的個人記帳與分帳 App。

## 1. 不可妥協護欄（Guardrails）

1. **Privacy by Design（隱私優先 / 離線優先）**
   - 所有帳務資料僅儲存在手機本機 SQLite（Drift），不強制註冊或綁定帳號。
   - 收據掃描僅在手機記憶體中進行離線 OCR（Android: CameraX / `PickVisualMedia` + ML Kit Chinese v2；iOS: `AVCaptureSession` / `PHPicker` + Apple Vision），辨識完成立即釋放影像，絕不寫入磁碟或資料庫。
   - 保留完整 PII 遮罩（部分卡號、八達通號碼、電話含跨行、會員編號、持卡人姓名）與 SHA-256 `receipt_fingerprint` 去重。
   - 唯一對外網路行為僅限讀取公開匯率 API（Coinbase v2 主源 + `open.er-api.com` 備援），僅傳送 3 碼幣別代碼，零 PII。
2. **Monetary Precision（金額精準度）**
   - 嚴禁使用 `double` / `float` 進行任何金額、分帳、餘額或匯率運算。
   - 領域層全面採用 `package:decimal` 搭配明確 `ROUND_HALF_UP`（2 位小數金額、6 位小數匯率）；SQLite 欄位以 `TEXT` 精確儲存。
   - 透過 `shared/test_vectors/*.json` 驗證 Dart 輸出與 Python `decimal.Decimal` 100% 一致。
3. **資料可攜性**
   - 100% 相容既有 `schema_version = 1` JSON 備份/還原格式，電腦版與手機版可雙向匯入還原。

## 2. 技術棧與分層

- **框架**：Flutter (Dart) + Riverpod + `go_router`
- **本機資料庫**：Drift (SQLite) — 對應現有 12 張資料表
- **跨語言測試向量**：`scripts/export_test_vectors.py` → `shared/test_vectors/*.json` → `mobile/test/`
- **CI/CD**：`.github/workflows/mobile-ci.yml`（`flutter analyze`、`flutter test`、Android Release APK、macOS 未簽署 `.ipa`）

## 3. 分階段里程碑（M0 – M5）

- **M0：專案骨架、SDK 環境、黃金向量基礎與 CI 管線**
  - 安裝 Flutter SDK、建立 `mobile/`、設定 `money.dart` + Bento 主題骨架、建立 `money.json` 跨語言測試與 Android/iOS CI。
- **M1：SQLite 底座＋核心個人記帳（MVP）**
  - Drift 12 張表與種子資料；移植 `balances`、`overview`、`quick_entry`；完成總覽、交易、帳戶（含轉帳與封存）、快速記帳彈窗與基礎設定。
- **M2：多幣別核心＋匯率計算機＋自動更新**
  - 移植 `fx` 領域與雙來源公開匯率客戶端（含 JSON 數值防浮點解析）；完成匯率計算機、下拉更新與凍結歷史匯率快照。
- **M3：本機離線收據 OCR＋多行品名合併＋PII 遮罩**
  - 實作 Android/iOS 原生記憶體串流 OCR 插件，統一回傳左上原點 `OcrBox`；移植雙欄合併與 `receipts.py` 解析引擎；支援拍照、相簿選圖與貼上文字。
- **M4：群組分帳＋週期記帳＋預算＋年度分析＋v1 JSON 備份互通**
  - 移植 `splitting`（ADR-0002 整數進位與付款人吸收尾差）、`settlements`、`recurring`、`budget`、`analytics`；加入聯絡人單選帶入成員名稱；完成 v1 JSON 備份互通與年度 CSV/JSON 匯出。
- **M5（選配擴充）：端對端加密（E2EE）多人即時共享分組**
  - 透過一次性加密邀請連結／QR Code 共享單一分組，零知識中繼儲存密文，不需帳號與上傳通訊錄，個人帳本仍 100% 留存本機。
