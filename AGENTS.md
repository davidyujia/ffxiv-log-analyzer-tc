---
description: FFXIV 繁中戰鬥紀錄分析器的版本規範、命名限制與專案慣例
---

# 專案開發規範

## 1. 版本號規範（語意化版本 SemVer 2.0.0）
- 參照 https://semver.org/lang/zh-TW/，版本號維持 `MAJOR.MINOR.PATCH` 格式，並於 `index.html` 中透過 `APP_VERSION` 與 `APP_UPDATED_DATE`（`YYYY-MM-DD`）統一管理：
  - **左上角標題旁標籤**：顯示 `vMAJOR.MINOR.PATCH`（例如 `v1.1.0`）。
  - **首頁右下角版本列**：顯示 `vMAJOR.MINOR.PATCH (YYYY-MM-DD)`（例如 `v1.1.0 (2026-12-16)`）。
- 僅在**準備推送至 GitHub** 時才依本次所有未推送變更的最高影響層級遞增一次 `APP_VERSION`（同一輪尚未推送的多次修改不重複跳號），並將 `APP_UPDATED_DATE` 更新為當日日期：
  - **MAJOR（主版本）**：不相容的資料格式或架構變更。
  - **MINOR（次版本）**：向下相容的新增功能。
  - **PATCH（修訂號）**：向下相容的問題修正、補齊技能／寵物譯名或微調。
- 每次更新版本時須同步更新專案根目錄的 `CHANGELOG.md`：
  - 章節標題**只記錄到次版本號**（格式如 `## v1.1`），不為修訂號另開章節。
  - 同一主／次版本下的修訂號（`PATCH`）更新內容直接附加於該次版本章節下方。

## 2. 隱私限制
- 不可在追蹤檔案中寫入本機個人路徑、角色 ID（`FFXIV_CHR...`）、真實玩家名稱或內嵌 `.log` 戰鬥資料。

## 3. FFXIV 繁體中文版（TC）介面與解析慣例
- 職業全名須以繁中版官方網站 https://www.ffxiv.com.tw/web/intro/job/index.html 為準（防護：騎士、戰士、暗黑騎士、絕槍戰士；治療：白魔道士、學者、占星術師、賢者；近戰：武僧、龍騎士、忍者、武士、奪魂者、毒蛇劍士；遠敏：吟遊詩人、機工士、舞者；法系：黑魔道士、召喚士、赤魔道士、繪靈法師）；職業標籤統一使用**繁體中文簡稱**（如 `白魔`、`暗騎`、`絕槍`、`毒蛇`、`奪魂`、`繪靈` 等），技能與召喚物名稱亦以台服繁體中文官方譯名為準。
- 單場匯出的獨立 HTML 報告為純檢視介面，須隱藏「選擇 log 資料夾」、「開啟 .log 檔案」與「匯出此場 HTML 報告」按鈕。
- 場次過濾預設勾選「隱藏 PvP」、「只看 Boss」、「隱藏 <15 秒」。
- 網站圖示（Favicon）須以 **Base64 SVG 內嵌於 `index.html`**（不依賴外部圖檔），且須與左上角標題方塊（`.brand-icon`）視覺樣式保持一致。

## 4. Git Commit 規範（Conventional Commits 1.0.0）
- 參照 https://www.conventionalcommits.org/zh-hant/v1.0.0/，提交訊息須採用 `<type>[optional scope]: <description>` 格式：
  - `feat:` 新增功能（對應 SemVer `MINOR`）
  - `fix:` 問題修正（對應 SemVer `PATCH`）
  - `docs:` 僅修改文件（如 `README.md`、`CHANGELOG.md`、`AGENTS.md`）
  - `style:` 格式微調（不影響邏輯）
  - `refactor:` 重構程式碼（非新功能亦非修正）
  - `chore:` 建置流程、`.gitignore` 或其他雜項
- 若包含不相容的破壞性變更，須於類型後加 `!`（如 `feat!:`）或於頁尾註明 `BREAKING CHANGE:`（對應 SemVer `MAJOR`）。
