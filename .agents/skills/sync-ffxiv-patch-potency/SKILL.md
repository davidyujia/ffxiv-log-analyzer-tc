---
name: sync-ffxiv-patch-potency
description: >-
  Checks the official FFXIV Traditional Chinese patch notes (https://www.ffxiv.com.tw/web/special/patchnote_log/)
  for any game patches newer than GAME_PATCH_VERSION in index.html, extracts job skill potency,
  DoT/HoT duration, shield multiplier, and new skill/raid updates, and applies them to index.html. Use when the user asks to sync FFXIV patch notes, update skill potencies for a new
  patch, or invokes sync-ffxiv-patch-potency.
---

# FFXIV 繁中版更新筆記技能威力同步流程

從《FFXIV 繁體中文版》官方更新筆記（`https://www.ffxiv.com.tw/web/special/patchnote_log/`）檢查自目前基準版本之後的新改版，將技能威力、DoT／HoT 持續時間、護盾倍率與新技能／新副本命名自動同步至 `index.html`。

## 執行步驟

### 1. 讀取目前基準遊戲版本
從專案根目錄的 `index.html` 讀取：
- `const GAME_PATCH_VERSION = '...';`（例如 `'7.3'`）

> **增量檢查原則**：僅需檢查**嚴格大於 `GAME_PATCH_VERSION`** 的新版本更新筆記（例如目前為 `7.3`，則只需檢查 `7.31`、`7.35`、`7.4` 等後續版本，無須重覆檢查舊版）。

### 2. 查詢官方更新筆記清單與新版本內文
1. 前往或搜尋官方更新筆記總覽頁：`https://www.ffxiv.com.tw/web/special/patchnote_log/`（可使用 `search_web` 或 `browser` 子代理檢視最新公告連結；若無新於 `GAME_PATCH_VERSION` 的版本，直接向使用者回報目前已是最新即可，不需修改檔案）。
2. 針對每個**新於 `GAME_PATCH_VERSION`** 的版本（依版本號由舊到新依序處理），開啟該版本的繁中官方更新筆記，重點檢視：
   - **「戰鬥系統」→「職業／特職技能調整」**（包含所有技能威力變更、持續時間調整、護盾倍率變更、新增或改名技能）
   - **「副本／討伐殲滅戰／大型任務」**（檢查是否有新的單王副本命名規則需要加入 `RE_BOSS_DUTY`）
   - 必要時可一併對照台服官網特職指南（`https://www.ffxiv.com.tw/web/intro/job/index.html`）確認繁中正式譯名。

### 3. 比對並批次更新 `index.html`
依各新版本的調整內容，更新 `index.html` 中對應的資料表：

1. **`DOT_SPEC`**（DoT 估算表）：
   - 更新有變動的技能 `direct`（初擊直傷威力）、`tick`（每 3 秒持續威力）、`dur`（最大持續秒數）或 `status`（狀態名）。
   - 若有技能新增或移除 DoT 效果，同步更新 `DOT_SPEC` 與 `DOT_SKILLS`。
2. **`HOT_SPEC`**（HoT 估算表）：
   - 更新有變動的技能 `direct`（直接治療威力）、`tick`（每 3 秒持續治療威力）、`dur`（最大持續秒數）或 `status`。
   - 若有技能新增或移除 HoT 效果，同步更新 `HOT_SPEC` 與 `HOT_SKILLS`。
3. **`CALIB_DMG_POTENCY` 與 `CALIB_HEAL_POTENCY`**（純 DoT／純 HoT 反推單價用的主力技能威力校正表）：
   - 更新主力填充技（如 `閃灼`、`極炎法`、`注藥III`、`落陷凶星`、`救療`、`醫養`、`陽星合相` 等）的威力數值，確保純 DoT／HoT 估算基準準確。
4. **`getShieldMultiplier()` 與 `RE_SHIELD_LOST`**（護盾倍率估算）：
   - 若學者／賢者／占星／白魔等護盾技能的護盾倍率（例如 180%、320%）或狀態名稱有調整，同步更新。
5. **技能／減傷／副本清單**：
   - 若改版新增了新技能、新減傷、新 LB 或新系列單王副本，同步更新 `JOBS.<CODE>.skills`、`MITIGATION_BUFFS`、`NON_DMG_SKILLS`、`LB_SKILLS` 或 `RE_BOSS_DUTY`。
6. **更新基準遊戲版本**：
   - 將 `index.html` 中的 `GAME_PATCH_VERSION` 更新為本次同步完成的最新 Patch（例如 `'7.35'` 或 `'7.4'`）。

### 4. 驗證修改完整性與隱私規範
修改完成後確認：
- `index.html` 的 JS 語法與資料表引號／大括號成對無誤，所有 `$('...')` DOM ID 皆存在。
- 遵守 `AGENTS.md` 第 2 節（不寫入任何本機路徑、角色 ID 或真實玩家名稱）與第 3 節（維持台服繁中官方譯名）。

### 5. 回報結果
向使用者精簡回報：
- 本次檢查的遊戲版本區間（例如 `Patch 7.3 → Patch 7.4`）與官方更新筆記來源。
- 以條列或對照表列出所有實際變更的技能威力／持續時間／護盾倍率（舊值 → 新值）；若某版本無任何相關威力變動也須明確說明。
- 依 `AGENTS.md` 第 1 節，**先不跳動 `APP_VERSION`**，詢問使用者是否要更新版本號與 `CHANGELOG.md` 並推上 GitHub。
