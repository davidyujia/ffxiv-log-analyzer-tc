---
name: ffxiv-audit-logs
description: >-
  Audits all of the user's FFXIV Traditional Chinese (.log) files against index.html
  in one full pass to detect and batch-patch all missing job skills across all 21 jobs,
  half-width/full-width punctuation mismatches, duplicate job skills, pure-heal NON_DMG_SKILLS,
  pets, revive/LB/mitigation buffs, and combat/heal/death/loot/chat/PvP/zone rules.
  Use when the user asks to check new FFXIV logs, audit a specific job's skills,
  find parsing gaps, or invokes ffxiv-audit-logs.
---

# FFXIV 繁中原生 `.log` 全面檢查與自動補齊流程

一次掃描全部本機 FFXIV 繁體中文版 `.log` 檔並比對專案根目錄的 `index.html`，涵蓋靜態語法／符號體檢與全部 21 職業的逐段 PvE 技能盤點，**自動批次補齊所有確定的缺漏並複驗**，無需使用者逐一指定職業。

## 執行步驟

### 1. 執行全面掃描腳本
以 PowerShell 執行 [audit-logs.ps1](./scripts/audit-logs.ps1)（腳本內建 C# 解碼器，掃描 100+ 檔僅需數秒；因需讀取本機 `My Games` / OneDrive 內的 `.log` 資料夾，若沙盒權限受限請改以非沙盒模式執行）：

```powershell
# 預設：一次掃描全部 log 檔與全部 21 職業（切勿預設只掃少數小時或單一職業）
powershell -NoProfile -ExecutionPolicy Bypass -File .agents\skills\ffxiv-audit-logs\scripts\audit-logs.ps1

# 僅在使用者明確指定時才加上條件篩選
powershell -NoProfile -ExecutionPolicy Bypass -File .agents\skills\ffxiv-audit-logs\scripts\audit-logs.ps1 -HoursBack 12 -JobFilter RDM
```

> 腳本會自動尋找本機最新修改的 `FINAL FANTASY XIV - TC\FFXIV_CHR*\log` 資料夾，並自動按副本／時間區段切分玩家紀錄（即使同一玩家換職業也不會漏掃），同時完整隔離 PvP 區域以免 PvP 技能混入 PvE 職業清單。

### 2. 逐項檢核並**一次批次補齊** `index.html`
**重要原則**：只要使用者未限定特定職業，就必須**在同一輪內把以下全部 10 項發現到的真實缺漏一次補進 `index.html`**，不可只列出摘要讓使用者逐一要求檢查。

1. **`STATIC CHECK: HALF-WIDTH MIDDLE DOT`**：
   - 繁中版 log 一律使用全形中點 `・`（U+30FB），不可只列半形 `·`（U+00B7）。凡出現此警告的 `JOBS` 或 `PET_TO_JOB` 條目，一律補齊全形 `・` 譯名（可保留原條目向下相容或直接補齊）。
2. **`STATIC CHECK: DUPLICATE SKILLS ACROSS JOBS`**：
   - 同一個技能不可出現在兩個以上職業的 `JOBS.<CODE>.skills`（否則 `SKILL_TO_JOB` 會互蓋）。若屬跨職業共有技能（如秘術師／學者／召喚士共用的 `吸取能量`、`能量吸收`、`毀滅`、`復生` 等），請移至 `SHARED_FALLBACK_SKILLS` 或通用清單，不可重複寫在多個職業內。
3. **`UNKNOWN PETS`**：
   - 確認繁中版官方寵物名稱，補入 `PET_TO_JOB`（對應 `SMN`、`SCH`、`MCH`、`NIN`、`DRK`、`WHM`、`AST`）。
4. **`PLAYERS WITH NO MATCHED JOB (PVE)`**：
   - 檢查未辨識出職業的玩家施放技能，將專屬技能補入 `JOBS.<CODE>.skills`（或劇情 NPC 加入 `TRUST_NPCS`）。
5. **`CROSS-JOB ACTIONS (POSSIBLE UNLISTED LB / ROLE / SHARED)`**：
   - 凡同時被 2 個以上不同 PvE 職業施放、卻未出現在通用清單的技能，極高機率是未登錄的 **LB（如 `英勇斬擊`、`衝天怒射`、`蒼天破碎`）**、**職能技能（如 `復原`、`營救`）** 或 **分支共用技能（如 `吸取能量`）**。先辨別歸類至 `LB_SKILLS`、`SHARED_FALLBACK_SKILLS` 或腳本的 `$commonRoleSkills`，切勿塞進單一職業造成誤判。
6. **`UNLISTED PVE SKILLS BY JOB (ALL SEGMENTS)`**：
   - 針對**所有列出缺漏的職業**，逐一過濾掉非職業專屬動作（如副本載具／機關技能、藥水／食物、共通職能技能、PvP 漏網技能）後，**一次全部補齊**至對應的 `JOBS.<CODE>.skills`（職業名稱與簡稱遵守 `AGENTS.md` 第 3 節），並同步檢查 `guessJobBySkillPattern` 是否需調整。
   - 若發現某技能其實是兩個職業共用（例如秘術師分支 `吸取能量`），勿塞進單一職業造成誤判，改放 `SHARED_FALLBACK_SKILLS`。
7. **`UNLISTED HEAL / NON-DMG SKILLS`**：
   - 凡在 log 中只產生治療（`0x2D`）且從不造成傷害（`0x29`）的純治療／護盾技能（如 `赤療傷`、`治療之華爾滋`、`深仁厚澤`、`自生II`、`均衡預後II`、`意氣軒昂之策` 等），同步補入 `NON_DMG_SKILLS`（若具護盾倍率則一併檢查 `getShieldMultiplier` 與 `RE_SHIELD_LOST`）。
8. **`UNLISTED REVIVE / ENEMY MIT / FRIENDLY MIT BUFFS`**：
   - `REVIVE` → 補入 `REVIVE_SKILLS`（並確認同步於 `NON_DMG_SKILLS`）。
   - `ENEMY_MIT` → 補入 `ENEMY_MIT_DEBUFFS`。
   - `MIT_BUFF` → 確認屬於真正的玩家減傷／護盾／防禦增益（排除純進攻或無關狀態，如坦克開盾姿態不算減傷）後，補入 `MITIGATION_BUFFS`。
9. **`UNMATCHED DMG / HEAL / DEATH / LOOT`**：
   - 檢查是否出現新的繁中句型（格擋／招架、特殊機制、擲骰或 LB 譯名），補齊對應正規表達式或 `LB_SKILLS`。
10. **`UNMAPPED LOW CODES` / `ZONE SYS` / `DUTIES / PVP`**：
   - 檢查是否出現未登錄的聊天頻道代碼、新 PvP 戰場據點播報、多波次 Boss 副本或新區域／住宅區訊息，補入 `getChatChannel`、`RE_PVP_ENTER`、`resolvePvpLabel`、`buildChatLocations` 或 `RE_BOSS_DUTY`。
11. **場次切分與結構異常體檢（8 項自動巡檢）**：
   - **`SUSPICIOUS UNPAIRED UNSEAL / SEAL`**：凡前面沒有「被封鎖」卻命中 `RE_UNSEAL_SYS`／`RE_ARENA_SEAL` 的系統訊息（例如舊副本道中拿鑰匙開門的裸「`封鎖解除了……`」），必須收緊正規表達式，避免把道中小怪誤判成 Boss 戰。
   - **`POSSIBLE UNLISTED SINGLE-BOSS DUTIES`**：全程無場地封鎖訊息且不在 `RE_BOSS_DUTY` 的副本（若屬單王討伐戰／高難／團本），補入 `RE_BOSS_DUTY`。
   - **`LONG COMBAT GAPS IN BOSS/SEALED DUTY (>=55s)`**：檢查長轉場／演出階段是否已被 `inSealedArena` 或 `RE_BOSS_DUTY` 保護，避免被預設 60 秒脫戰間隔誤拆。
   - **`POSSIBLE MISSING DOT/HOT CALIBRATION`**：若玩家施放了 `direct: 0` 的 DoT／HoT 卻沒有任何命中 `CALIB_DMG_POTENCY`／`CALIB_HEAL_POTENCY` 的基準技能，補齊該職業的威力校準基準。
   - **`POSSIBLE UNLISTED TRUST NPCS`**：檢查未收錄的劇情輔助幻體 NPC 名稱，補入 `TRUST_NPCS`。
   - **`DOT/HOT STATUS NAME MISMATCH`**：檢查 `DOT_SPEC`／`HOT_SPEC` 中被施放 ≥2 次卻從未在 2 秒內出現預期狀態名的技能，對照實際附加的狀態名補上 `status` 欄位，避免該 DoT／HoT 靜默估算為 0 跳。
   - **`BOSS ENCOUNTERS WITHOUT CLEAR/KILL/WIPE`**：檢查結束時既無擊殺、無通關訊息／寶箱、也無滅團的 Boss 戰（如雙王戰或退場型 Boss）。
   - **`UNATTRIBUTED PVE SKILL DMG`**：檢查無近期 `0x2B` 可歸屬而落入「未知技能」的高頻延遲傷害或特殊機制。

### 3. 強制複驗與隱私檢核
批次修改完 `index.html` 後，**必須重跑一次 `audit-logs.ps1`** 驗證：
- `HALF-WIDTH MIDDLE DOT`、`DUPLICATE SKILLS`、`UNKNOWN PETS`、`UNMATCHED DMG/HEAL/DEATH/LOOT`、`UNLISTED REVIVE/ENEMY_MIT` 皆為 0。
- `UNLISTED PVE SKILLS BY JOB`、`UNLISTED HEAL / NON-DMG SKILLS`、`MIT_BUFF` 不再殘留任何應收錄的真實職業技能／減傷（僅允許副本載具、活動動作、姿態切換或非減傷增益等刻意排除項目）。
- 檢查 `index.html` 語法完整，並嚴格遵守 `AGENTS.md` 第 2 節：**絕不可將本機路徑、角色 ID（`FFXIV_CHR...`）、真實玩家名稱或 `.log` 原始資料寫入任何追蹤檔案**。

### 4. 回報結果
向使用者精簡回報：
- 本次掃描的總檔案數、總筆數、最新時間戳與涵蓋副本摘要。
- 依類別／職業彙整「已一次補齊的所有項目」與刻意排除的項目（如載具、通用動作、PvP 技能）。
- 依 `AGENTS.md` 第 1 節，**先不跳動 `APP_VERSION`**，詢問使用者是否要更新版本號與 `CHANGELOG.md` 並推上 GitHub。
