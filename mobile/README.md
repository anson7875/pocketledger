# PocketLedger Mobile (`pocketledger_mobile`)

PocketLedger 的獨立離線優先 Flutter Android 應用程式，提供快速記帳、離線收據 OCR、多幣別帳戶、匯率計算與零知識加密分帳分享，並與 Python PWA 版本保持 v1 JSON 備份雙向相容。

<p align="center">
  <img src="../docs/images/mobile-quick-entry.png" alt="PocketLedger Mobile — 圖示快捷記帳" width="300" />
</p>

## 功能亮點

- **對稱底部導覽列與置中 `+`**：左側為觀看檢視（`總覽` / `交易` / `分析`），正中間為快捷記帳 **`+`**，右側為操作功能（`收據` / `分帳` / `帳戶`）。
- **圖示快捷記帳（`+`）**：以 Phosphor Duotone 分類圖示磚配搭內建 `Decimal` `+`/`-` 數字鍵盤進行記帳，右上角可一鍵切換為單行文字快捷輸入（例如 `晚餐 240 #餐飲`）。
- **離線收據 OCR（`收據`）**：使用機上 ONNX Runtime（PP-OCRv4）於記憶體中完成繁體中文及英文收據辨識與 PII 遮罩，不將原始圖片寫入磁碟，亦不上傳至外部雲端。
- **分析與報表（`分析`）**：獨立頁面呈現淨資產走勢、多月收支對比、分類支出排行與年度資料匯出。
- **多幣別帳戶與匯率計算機**：支援 11 種常用貨幣、6 位小數 `Decimal` 匯率快照與即時換算。
- **零知識 E2EE 唯讀分帳連結（`分帳`）**：本機先以 AES-256-GCM 加密後再上傳至 Cloudflare Worker，解密金鑰僅保留於網址 `#k=` 片段中。

## 系統需求

- **Android 手機**：Android 7.0（API 24 / `minSdk 24`）或以上版本
- **自行編譯開發環境（僅開發者需要）**：Flutter SDK（`stable`）、JDK 17、Android SDK

---

## 安裝到 Android 手機

### 方法一：直接下載 GitHub Actions 預先編譯好的 APK（無需安裝 Flutter）

1. 前往 GitHub 的 [Mobile CI 工作流程頁面](https://github.com/anson7875/pocketledger/actions/workflows/mobile-ci.yml)（需先登入 GitHub 帳號才能下載 Artifact），點選 `main` 分支最新的成功（綠色勾勾）執行紀錄。
2. 在頁面下方的 **Artifacts** 區塊下載 **`pocketledger-android-release-apk`**。
3. 解壓縮取得 `app-release.apk`，透過 USB 傳輸線、Quick Share 或雲端硬碟傳送到 Android 手機。
4. 在手機上點擊 `app-release.apk` 安裝；若系統提示安全性限制，請依指示為檔案管理員或瀏覽器開啟 **「允許安裝未知來源應用程式」**（Install unknown apps）。

### 方法二：本機從原始碼編譯並安裝（開發者適用）

1. **建置 Release APK**（於專案根目錄執行）：

   ```bash
   cd mobile
   flutter pub get
   flutter build apk --release --split-per-abi
   ```

   完成後會在 `mobile/build/app/outputs/flutter-apk/` 產生各 CPU 架構對應的 APK：
   - `app-arm64-v8a-release.apk`：**絕大多數現代 64 位元 Android 手機**（體積較小，建議優先使用）
   - `app-armeabi-v7a-release.apk`：較舊的 32 位元 Android 手機
   - `app-x86_64-release.apk`：電腦端 x86_64 Android 模擬器

   *(如需單一通用 APK，可改執行 `flutter build apk --release` 產生 `app-release.apk`。)*

2. **傳送或安裝到實機（擇一）**：
   - **USB 檔案傳輸（MTP）**：用有線連接手機與電腦（選擇「檔案傳輸」模式），將 `app-arm64-v8a-release.apk` 複製到手機的 `Download` 資料夾，再到手機上點擊檔案安裝。
   - **透過 ADB 安裝**（手機需開啟「開發人員選項 → USB 偵錯」）：
     ```bash
     adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
     ```
   - **直接部署到已連線的實機或模擬器**：
     ```bash
     flutter run --release
     ```

---

## 重要注意事項（升級備份與 Windows 路徑）

- **切換安裝來源前請先備份**：目前 GitHub Actions CI 與本機編譯出的 Release APK 各自使用預設的開發簽章金鑰，無法直接覆蓋升級。若要從 CI 版本改裝本機編譯版本（或反之），請先在 App 內的 **帳戶 → 本地備份與還原** 匯出 v1 JSON 備份，解除安裝舊版後再安裝新版並匯入還原。
- **Windows 非 ASCII 路徑注意**：若專案位於包含中文字元或特殊符號的路徑（例如 OneDrive 的 `文件` 資料夾），執行 Android NDK / Gradle / Dart 編譯指令時可能會失敗。建議將專案複製到純英文路徑（例如 `C:\dev\pocketledger`），或先以 `subst` 掛載暫時英文磁碟機代號後再執行 `flutter build apk`。

---

## 開發與測試指令

```bash
cd mobile
flutter pub get
flutter analyze
flutter test
flutter run
```

## 相關文件

- 專案主文件與 PWA 安裝教學：[../README.md](../README.md)
- 手機版架構與里程碑路線圖（`M0`–`M5`）：[../docs/mobile-roadmap.md](../docs/mobile-roadmap.md)
- E2EE 分帳分享後端（Cloudflare Worker）：[../share_worker/README.md](../share_worker/README.md)
