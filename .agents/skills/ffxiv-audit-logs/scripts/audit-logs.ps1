param(
  [string]$LogDir = '',
  [string]$HtmlPath = '',
  [int]$HoursBack = 0,
  [string]$JobFilter = ''
)

$ErrorActionPreference = 'Stop'

if (-not $HtmlPath) {
  $HtmlPath = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))) 'index.html'
}
if (-not (Test-Path $HtmlPath)) {
  throw "index.html not found at: $HtmlPath"
}

if (-not $LogDir) {
  $roots = @(
    (Join-Path $env:USERPROFILE 'OneDrive\文件\My Games\FINAL FANTASY XIV - TC'),
    (Join-Path $env:USERPROFILE 'Documents\My Games\FINAL FANTASY XIV - TC'),
    (Join-Path $env:USERPROFILE 'OneDrive\Documents\My Games\FINAL FANTASY XIV - TC')
  )
  $candidates = @()
  foreach ($r in $roots) {
    if (Test-Path $r) {
      Get-ChildItem $r -Directory -Filter 'FFXIV_CHR*' | ForEach-Object {
        $ld = Join-Path $_.FullName 'log'
        if (Test-Path $ld) {
          $newest = Get-ChildItem $ld -Filter '*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
          if ($newest) {
            $candidates += [pscustomobject]@{ Dir = $ld; Time = $newest.LastWriteTime }
          }
        }
      }
    }
  }
  $best = $candidates | Sort-Object Time -Descending | Select-Object -First 1
  if (-not $best) {
    throw 'Could not auto-detect FFXIV TC log directory. Please pass -LogDir.'
  }
  $LogDir = $best.Dir
}

# Fast C# binary SeString log decoder (runs ~20x faster than byte-by-byte PowerShell)
if (-not ('FfxivAuditDecoder' -as [type])) {
  Add-Type -Language CSharp -TypeDefinition @"
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;

public struct FfxivLogEntry {
  public uint Ts;
  public ushort Code;
  public int Ev;
  public int Hi;
  public bool IsStart;
  public string Body;
}

public static class FfxivAuditDecoder {
  private static string CleanText(byte[] buf, int len) {
    if (len == 0) return "";
    string s = Encoding.UTF8.GetString(buf, 0, len);
    StringBuilder sb = null;
    for (int i = 0; i < s.Length; i++) {
      char c = s[i];
      if (c >= '\uE000' && c <= '\uF8FF') {
        if (sb == null) { sb = new StringBuilder(s.Length); sb.Append(s, 0, i); }
        if (c == '\uE06F') sb.Append('\u25B8');
      } else if (sb != null) {
        sb.Append(c);
      }
    }
    return (sb != null ? sb.ToString() : s).Trim();
  }

  public static List<FfxivLogEntry> ReadFile(string path, long cutoffTs) {
    var list = new List<FfxivLogEntry>(1024);
    byte[] bytes = File.ReadAllBytes(path);
    if (bytes.Length < 12) return list;
    uint startIdx = BitConverter.ToUInt32(bytes, 0);
    uint endIdx   = BitConverter.ToUInt32(bytes, 4);
    if (endIdx <= startIdx) return list;
    int count = (int)(endIdx - startIdx);
    if (count <= 0 || count > 20000) return list;
    int dataStart = 8 + count * 4;
    if (dataStart >= bytes.Length) return list;

    byte[] curBuf = new byte[4096];
    var parts = new List<string>(4);
    uint prev = 0;

    for (int i = 0; i < count; i++) {
      uint endOff = BitConverter.ToUInt32(bytes, 8 + i * 4);
      if (endOff <= prev) break;
      int pos = dataStart + (int)prev;
      int len = (int)(endOff - prev);
      prev = endOff;
      if (len < 8 || pos + len > bytes.Length) break;

      uint ts = BitConverter.ToUInt32(bytes, pos);
      if (cutoffTs > 0 && ts < cutoffTs) continue;
      ushort code = BitConverter.ToUInt16(bytes, pos + 4);

      parts.Clear();
      int curLen = 0;
      int p = pos + 8;
      int end = pos + len;
      while (p < end) {
        byte b = bytes[p];
        if (b == 0x02 && p + 2 < end) {
          byte t = bytes[p + 1];
          byte lb = bytes[p + 2];
          int q = p + 3;
          int pl = 0;
          if (lb < 0xF0) pl = lb - 1;
          else if (lb == 0xF0 && q < end) { pl = bytes[q]; q += 1; }
          else if (lb == 0xF1 && q < end) { pl = bytes[q] << 8; q += 1; }
          else if (lb == 0xF2 && q + 1 < end) { pl = (bytes[q] << 8) | bytes[q + 1]; q += 2; }
          else if (lb == 0xF4 && q + 2 < end) { pl = (bytes[q] << 16) | (bytes[q + 1] << 8) | bytes[q + 2]; q += 3; }
          if (pl >= 0 && q + pl < end && bytes[q + pl] == 0x03) {
            if (t == 0x12 && pl == 1 && bytes[q] == 0x59) {
              if (curLen >= curBuf.Length) Array.Resize(ref curBuf, curBuf.Length * 2);
              curBuf[curLen++] = 0x40;
            }
            p = q + pl + 1;
            continue;
          }
        }
        if (b == 0x1F) {
          parts.Add(CleanText(curBuf, curLen));
          curLen = 0;
          p++;
          continue;
        }
        if (curLen >= curBuf.Length) Array.Resize(ref curBuf, curBuf.Length * 2);
        curBuf[curLen++] = b;
        p++;
      }
      parts.Add(CleanText(curBuf, curLen));

      string body;
      if (parts.Count >= 3) {
        if (parts.Count == 3) body = parts[2];
        else {
          var sb = new StringBuilder();
          for (int k = 2; k < parts.Count; k++) {
            if (k > 2) sb.Append(' ');
            sb.Append(parts[k]);
          }
          body = sb.ToString().Trim();
        }
      } else {
        body = string.Join(" ", parts.ToArray()).Trim();
      }

      list.Add(new FfxivLogEntry {
        Ts = ts,
        Code = code,
        Ev = code & 0x7F,
        Hi = code & 0xF800,
        IsStart = (code & 0x80) != 0,
        Body = body
      });
    }
    return list;
  }
}
"@
}

$html = Get-Content $HtmlPath -Raw -Encoding UTF8

# 1. Extract tables from index.html & run static hygiene checks
$jobSkillsMap = @{}
$skillToJobs  = @{}
$knownSkills  = New-Object System.Collections.Generic.HashSet[string]
$halfDotWarns = New-Object System.Collections.Generic.List[string]

$jobBlock = [regex]::Match($html, 'const JOBS = \{[\s\S]*?\n  \};').Value
foreach ($m in [regex]::Matches($jobBlock, "(\w+):\s*\{[^}]*skills:\s*\[([^\]]+)\]")) {
  $jc = $m.Groups[1].Value
  $set = New-Object System.Collections.Generic.HashSet[string]
  foreach ($s in [regex]::Matches($m.Groups[2].Value, "'([^']+)'")) {
    $sk = $s.Groups[1].Value
    [void]$set.Add($sk)
    [void]$knownSkills.Add($sk)
    if (-not $skillToJobs.ContainsKey($sk)) { $skillToJobs[$sk] = New-Object System.Collections.Generic.List[string] }
    if (-not $skillToJobs[$sk].Contains($jc)) { $skillToJobs[$sk].Add($jc) }
  }
  $jobSkillsMap[$jc] = $set
  foreach ($sk in $set) {
    if ($sk.Contains([char]0x00B7)) {
      $full = $sk.Replace([char]0x00B7, [char]0x30FB)
      if (-not $set.Contains($full)) {
        $halfDotWarns.Add("JOBS.$jc : '$sk' missing full-width '$full'")
      }
    }
  }
}

$extractSet = {
  param([string]$pattern)
  $set = New-Object System.Collections.Generic.HashSet[string]
  $blk = [regex]::Match($html, $pattern).Value
  foreach ($s in [regex]::Matches($blk, "'([^']+)'")) { [void]$set.Add($s.Groups[1].Value) }
  return $set
}

$knownPets = New-Object System.Collections.Generic.HashSet[string]
$petBlock  = [regex]::Match($html, 'const PET_TO_JOB = \{[\s\S]*?\n  \};').Value
foreach ($m in [regex]::Matches($petBlock, "'([^']+)'\s*:")) { [void]$knownPets.Add($m.Groups[1].Value) }
foreach ($pn in $knownPets) {
  if ($pn.Contains([char]0x00B7)) {
    $full = $pn.Replace([char]0x00B7, [char]0x30FB)
    if (-not $knownPets.Contains($full)) {
      $halfDotWarns.Add("PET_TO_JOB : '$pn' missing full-width '$full'")
    }
  }
}

$trustNpcs = New-Object System.Collections.Generic.HashSet[string]
$trustBlock = [regex]::Match($html, 'const TRUST_NPCS = \{[\s\S]*?\n  \};').Value
foreach ($m in [regex]::Matches($trustBlock, "'([^']+)'\s*:")) { [void]$trustNpcs.Add($m.Groups[1].Value) }

$sharedFallback = New-Object System.Collections.Generic.HashSet[string]
$sfBlock = [regex]::Match($html, 'const SHARED_FALLBACK_SKILLS = new Map\(\[[\s\S]*?\]\);').Value
foreach ($m in [regex]::Matches($sfBlock, "\['([^']+)'")) { [void]$sharedFallback.Add($m.Groups[1].Value) }

$pvpOnlySkills = & $extractSet 'const PVP_ONLY_SKILLS = new Set\(\[[^\]]+\]\);'
$nonDmgSkills  = & $extractSet 'const NON_DMG_SKILLS = new Set\(\[[\s\S]*?\]\);'
$mitBuffSet    = & $extractSet 'const MITIGATION_BUFFS = new Set\(\[[\s\S]*?\]\);'
$reviveSkills  = & $extractSet 'const REVIVE_SKILLS = new Set\(\[[^\]]+\]\);'
$enemyMitSet   = & $extractSet 'const ENEMY_MIT_DEBUFFS = new Set\(\[[^\]]+\]\);'

$lbSkills = New-Object System.Collections.Generic.HashSet[string]
$lbBlock  = [regex]::Match($html, 'const LB_SKILLS = new Map\(\[[\s\S]*?\]\);').Value
foreach ($m in [regex]::Matches($lbBlock, "\['([^']+)'")) { [void]$lbSkills.Add($m.Groups[1].Value) }

$extractJsRegex = {
  param([string]$varName)
  $m = [regex]::Match($html, "const $varName = /(.+?)/;")
  if ($m.Success) { return [regex]$m.Groups[1].Value }
  return [regex]'^$'
}
$reUnsealSysHtml = & $extractJsRegex 'RE_UNSEAL_SYS'
$reArenaSealHtml = & $extractJsRegex 'RE_ARENA_SEAL'
$reBossDutyHtml  = & $extractJsRegex 'RE_BOSS_DUTY'

$calibSkills = New-Object System.Collections.Generic.HashSet[string]
foreach ($blkPat in @('const CALIB_DMG_POTENCY = \{[\s\S]*?\n  \};', 'const CALIB_HEAL_POTENCY = \{[\s\S]*?\n  \};')) {
  $blk = [regex]::Match($html, $blkPat).Value
  foreach ($m in [regex]::Matches($blk, "'([^']+)'\s*:")) { [void]$calibSkills.Add($m.Groups[1].Value) }
}
$noDirectDotHot = New-Object System.Collections.Generic.HashSet[string]
$dotHotExpectedStatus = @{} # skill -> expected status name
foreach ($blkPat in @('const DOT_SPEC = \{[\s\S]*?\n  \};', 'const HOT_SPEC = \{[\s\S]*?\n  \};')) {
  $blk = [regex]::Match($html, $blkPat).Value
  foreach ($m in [regex]::Matches($blk, "'([^']+)'\s*:\s*\{([^}]+)\}")) {
    $skName = $m.Groups[1].Value
    $specBody = $m.Groups[2].Value
    if ($specBody -match 'direct:\s*0\b') { [void]$noDirectDotHot.Add($skName) }
    $sm = [regex]::Match($specBody, "status:\s*'([^']+)'")
    $dotHotExpectedStatus[$skName] = if ($sm.Success) { $sm.Groups[1].Value } else { $skName }
  }
}

# True cross-job role / universal actions (never job-exclusive)
$commonRoleSkills = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
  '攻擊','自動攻擊','返回','傳送','衝刺','坐騎',
  '醒夢','即刻詠唱','昏亂','昏沉','沉穩詠唱','沈穩詠唱','催眠',
  '鐵壁','挑釁','退避','雪仇','插言','下踢','親疏自行',
  '內丹','血浴','浴血','牽制','真北','掃腿',
  '速行','傷頭','傷足','傷腿',
  '康復','復原','救出','營救','驅魔','保護',
  '自癒','淨化','防禦','軍用聖靈藥','復生',
  '多變療傷','多變鐵壁','多變精神鏢','多變復甦','蛙火'
))

$nonMitBuffs = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
  '王家之盾','守護','保護','剛玉之淨','疾風之計','持續擺脫','疾風極意'
))

$files = Get-ChildItem $LogDir -Filter '*.log' | Sort-Object LastWriteTime
if (-not $files.Count) {
  Write-Host 'No .log files found.'
  exit 0
}
Write-Host "Total log files: $($files.Count), Latest: $($files[-1].Name) ($($files[-1].LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')))"

$cutoffTs = if ($HoursBack -gt 0) { [DateTimeOffset]::Now.AddHours(-$HoursBack).ToUnixTimeSeconds() } else { 0 }

$reActionExec    = [regex]'^(.+?)(?:發動了|詠唱了)「(.+?)」。$'
$reActionCast    = [regex]'^(.+?)(?:正在詠唱|正在發動)「(.+?)」。$'
$reChannelAct    = [regex]'^(.+?)正在發動「(.+?)」。$'
$reAutoDmg       = [regex]'^(.+?)發動攻擊\s*▸?\s*(直擊加暴擊！|暴擊！|直擊！)?\s*(.+?)(?:格擋住了！|招架住了！)?\s*受到了?(\d+)(?:\(([+-]\d+%)\))?點傷害。$'
$reSkillDmg      = [regex]'^▸?\s*(直擊加暴擊！|暴擊！|直擊！)?\s*(.+?)(?:格擋住了！|招架住了！)?\s*受到了?(\d+)(?:\(([+-]\d+%)\))?點傷害。$'
$reHpToOne       = [regex]'^▸?\s*(.+?)的HP變成了1。$'
$reProcHeal      = [regex]'^(暴擊！)?「(.+?)」恢復了(.+?)(\d+)點?HP。$'
$reSkillHeal     = [regex]'^▸?\s*(暴擊！)?\s*(.+?)恢復了(\d+)點?HP。$'
$reAbsorbHeal    = [regex]'^▸?\s*(.+?)吸收了(\d+)點?HP。$'
$reDeath         = [regex]'^(.+?)被(.+?)打倒了。$'
$reDeathNoKiller = [regex]'^(.+?)被打倒了[。！]?$'
$reFallen        = [regex]'^(.+?)(?:陷入了)?無法戰鬥(?:狀態)?[。！]?$'
$reKill          = [regex]'^(.+?)將(.+?)打倒了。$'
$reRevive        = [regex]'^(.+?)從無法戰鬥狀態復甦了。$'
$reLootRollStart = [regex]'^(.+?)對(.+?)擲骰。$'
$reLootRollNum   = [regex]'^(.+?)在(需求|貪婪)條件下對「(.+?)」擲出了(\d+)點。$'
$reLootPass      = [regex]'^(.+?)放棄了對「?(.+?)」?的擲骰。$'
$reBuffApply     = [regex]'^▸?\s*對(.+?)附加了「(.+?)」的效果。$'
$rePvpEnter      = [regex]'進入了PvP區域|參加了紛爭前線|水晶衝突|烈羽爭鋒|無垢的大地.*可契約|亞拉戈石文|亞拉戈(?:莊園遺跡|太陽神殿|市場遺跡)|塵封秘岩|昂薩哈凱爾|榮譽野|陣地戰'
$rePvpExit       = [regex]'離開了PvP區域|進入了休息區|成功發送了參加申請|^(海霧村|薰衣草苗圃|高腳孤丘|白銀鄉|穹頂皓天)第\d+區$'
$reSegSplit      = [regex]'任務開始|開始攻略|任務結束|結束了.*攻略|進入了PvP|離開了PvP|進入了休息區|等級同步已解除'
$reMitBuffHint   = [regex]'盾|壁|牆|幕|衛|護|陣|塗層|厚塗|堅石|即興|桑巴|行吟|策動|抗死|不僵|死鬥|行屍|星雲|預警|棄明|布道|獻奉|獻身|戮罪|極端|極致|節制|神祝|神愛撫|水流|庇護|鼓舞|激勵|幻光|疾風|怒濤|命運|天星|太陽星座|擢升|中間|日冕|均衡|整體|清汁|輸血|血印|剛玉|加護|金剛|殘影|內丹|血浴|親疏|魔罩|魔盾|列陣|神聖領域|鐵壁|復仇|擺脫|戰慄|大星雲|偽裝|光之心|石之心|超火流星|極光|全大赦|太陽神之衡|世界樹之幹'
$reEnemyMitHint  = [regex]'^(昏亂|昏沉|牽制|雪仇|武裝解除|武器卸除|武器解除|病毒)$'

$knownLowCodes = [System.Collections.Generic.HashSet[int]]::new([int[]]@(0x0001,0x0003,0x000A,0x000B,0x000C,0x000D,0x000E,0x000F,0x0010,0x0011,0x0012,0x0013,0x0014,0x0015,0x0016,0x0017,0x0018,0x001B,0x001C,0x001D,0x001E,0x0024,0x0025,0x0026,0x0027,0x0028,0x0029,0x002A,0x002B,0x002C,0x0039,0x003A,0x003B,0x003C,0x003E,0x0041,0x0044))

$unmatchedDmg       = New-Object System.Collections.Generic.List[string]
$unmatchedHeal      = New-Object System.Collections.Generic.List[string]
$unmatchedDeath     = New-Object System.Collections.Generic.List[string]
$unmatchedLoot      = New-Object System.Collections.Generic.List[string]
$unmappedCodes      = @{}
$petActors          = New-Object System.Collections.Generic.HashSet[string]
$duties             = New-Object System.Collections.Generic.List[string]
$zoneSys            = New-Object System.Collections.Generic.HashSet[string]
$unlistedRevives    = New-Object System.Collections.Generic.HashSet[string]
$unlistedEnemyMit   = New-Object System.Collections.Generic.HashSet[string]
$unlistedMitBuffs   = New-Object System.Collections.Generic.HashSet[string]
$possibleUnlistedLb = New-Object System.Collections.Generic.HashSet[string]
$pveDmgSkills       = New-Object System.Collections.Generic.HashSet[string]
$pveProcHealSkills  = New-Object System.Collections.Generic.HashSet[string]
$pveDirHealCounts   = @{} # skill -> immediate-next-line heal hit count (reduces party-group false positives)
$lastActMetaByHi    = @{} # hi -> @{ Skill; Ts; Seq }
$pveSkillBuffs      = @{} # skill -> HashSet of friendly buffs it applies
$suspiciousUnseal   = New-Object System.Collections.Generic.List[string]
$longBossGaps       = New-Object System.Collections.Generic.List[string]
$unlistedBossDuties = New-Object System.Collections.Generic.HashSet[string]
$unlistedTrustNpcs  = New-Object System.Collections.Generic.HashSet[string]
$curDuty            = ''
$inSealed           = $false
$curDutyHadSeal     = $false
$curDutyHasDmg      = $false
$lastBossDmgTs      = 0
$dotHotCastCounts   = @{} # skill -> PvE cast count
$dotHotMatched      = New-Object System.Collections.Generic.HashSet[string]
$dotHotSeenBuffs    = @{} # skill -> HashSet[string] of buffs seen within 2s of cast
$recentDotHotCasts  = New-Object System.Collections.Generic.List[hashtable]
$unattribDmgCount   = 0
$unattribHealCount  = 0
$unattribSamples    = New-Object System.Collections.Generic.List[string]
$bossNoOutcomeList  = New-Object System.Collections.Generic.List[string]
$curBossActive      = $false
$curBossStartDt     = ''
$curBossHasClear    = $false
$curBossHasKill     = $false
$curBossHasWipe     = $false
$curBossLastFile    = ''
$pendingUnsealCheck = $null # @{ File; StartDt; UnsealDt; Duty; Ts }

# Segment-scoped player skill tracking (handles players switching jobs across duties & cleanly isolates PvP)
$segId          = 0
$inPvp          = $false
$lastTs         = 0
$segIsPvp       = @{ 0 = $false }
$segPlayers     = @{} # "$segId|$actor" -> HashSet[string]
$pvpSkillSet    = New-Object System.Collections.Generic.HashSet[string]
$lastActByHi    = @{}
$lastFriendly   = $null
$scannedEntries = 0

foreach ($f in $files) {
  $entries = [FfxivAuditDecoder]::ReadFile($f.FullName, $cutoffTs)
  foreach ($e in $entries) {
    $scannedEntries++
    $ts = $e.Ts; $code = $e.Code; $ev = $e.Ev; $hi = $e.Hi; $body = $e.Body

    if ($pendingUnsealCheck -and ($ts - $pendingUnsealCheck.Ts) -gt 10) {
      $bossNoOutcomeList.Add("$($pendingUnsealCheck.File) $($pendingUnsealCheck.StartDt) | [$($pendingUnsealCheck.Duty)] (unsealed at $($pendingUnsealCheck.UnsealDt) without kill/clear/wipe)")
      $pendingUnsealCheck = $null
    }
    if ($lastTs -gt 0 -and ($ts - $lastTs) -gt 180) {
      $segId++
      $segIsPvp[$segId] = $inPvp
    }
    $lastTs = $ts

    if ($code -lt 0x0045 -and -not $knownLowCodes.Contains([int]$code)) {
      $hx = '0x{0:X4}' -f $code
      if (-not $unmappedCodes.ContainsKey($hx)) { $unmappedCodes[$hx] = $body }
    }

    switch ($ev) {
      0x39 {
        $dtSys = [DateTimeOffset]::FromUnixTimeSeconds($ts).ToLocalTime().ToString('MM/dd HH:mm:ss')
        if ($rePvpEnter.IsMatch($body)) {
          if (-not $inPvp) { $segId++; $inPvp = $true; $segIsPvp[$segId] = $true }
          $curDuty = ''; $inSealed = $false; $lastBossDmgTs = 0
        } elseif ($rePvpExit.IsMatch($body)) {
          if ($inPvp) { $segId++; $inPvp = $false; $segIsPvp[$segId] = $false }
          $curDuty = ''; $inSealed = $false; $lastBossDmgTs = 0
        } elseif ($body -match '^(?:「(.+?)」任務開始|開始攻略「(.+?)」)') {
          $segId++; $inPvp = $false; $segIsPvp[$segId] = $false
          $curDuty = if ($matches[1]) { $matches[1].Trim() } else { $matches[2].Trim() }
          $inSealed = $false; $curDutyHadSeal = $false; $curDutyHasDmg = $false; $lastBossDmgTs = 0
        } elseif ($body -match '^(?:「(.+?)」任務結束了|結束了「(.+?)」的攻略)') {
          $endedName = if ($matches[1]) { $matches[1].Trim() } elseif ($matches[2]) { $matches[2].Trim() } else { $curDuty }
          if ($curBossActive -and (-not $curBossHasClear) -and (-not $curBossHasKill) -and (-not $curBossHasWipe)) {
            $bossNoOutcomeList.Add("$curBossLastFile $curBossStartDt | [$endedName] (ended at duty_end without kill/clear/wipe)")
          }
          if ($endedName -and $curDutyHasDmg -and (-not $curDutyHadSeal) -and (-not $reBossDutyHtml.IsMatch($endedName))) {
            [void]$unlistedBossDuties.Add($endedName)
          }
          $segId++; $segIsPvp[$segId] = $inPvp
          $curDuty = ''; $inSealed = $false; $curDutyHadSeal = $false; $curDutyHasDmg = $false; $lastBossDmgTs = 0
          $curBossActive = $false; $curBossHasClear = $false; $curBossHasKill = $false; $curBossHasWipe = $false
        } elseif ($reSegSplit.IsMatch($body)) {
          $segId++; $segIsPvp[$segId] = $inPvp
        }

        if (-not $inPvp -and $body -match '小隊全員|全部.*?陷入無法戰鬥|返回開始地點|重新挑戰|攻略失敗|已全滅') {
          $curBossHasWipe = $true
        }
        if (-not $inPvp -and $body -match '任務完成|已達成目標|攻略成功|攻略完成|獲得了新的戰利品|隊伍中有初次執行該任務的隊員') {
          $curBossHasClear = $true
          $pendingUnsealCheck = $null
        }

        if (-not $inPvp -and $body -match '被封鎖還有\d+秒|將於\d+秒後封鎖|已被封鎖') {
          $inSealed = $true; $curDutyHadSeal = $true; $lastBossDmgTs = 0
          if (-not $curBossActive) {
            $curBossActive = $true; $curBossStartDt = $dtSys; $curBossLastFile = $f.Name
            $curBossHasClear = $false; $curBossHasKill = $false; $curBossHasWipe = $false
          }
        } elseif (-not $inPvp -and $body -notmatch '任務結束了|攻略結束' -and ($reUnsealSysHtml.IsMatch($body) -or $reArenaSealHtml.IsMatch($body))) {
          if (-not $inSealed) {
            $suspiciousUnseal.Add("$($f.Name) $dtSys | [$curDuty] $body")
          } elseif ($curBossActive -and (-not $curBossHasClear) -and (-not $curBossHasKill) -and (-not $curBossHasWipe)) {
            $pendingUnsealCheck = @{ File = $f.Name; StartDt = $curBossStartDt; UnsealDt = $dtSys; Duty = $curDuty; Ts = $ts }
          }
          $inSealed = $false; $lastBossDmgTs = 0
          $curBossActive = $false; $curBossHasClear = $false; $curBossHasKill = $false; $curBossHasWipe = $false
        }

        if ($body -match '任務開始|任務結束|開始攻略|結束了.*攻略|進入了PvP|離開了PvP') {
          $duties.Add("$($f.Name) $dtSys | $body")
        }
        if ($body -match '移動到了|副本區為|第\d+區$|進入了.+區|離開了.+區') {
          [void]$zoneSys.Add($body)
        }
      }
      0x3E {
        if (-not $inPvp -and $body -match '^獲得了\d+個亞拉戈.+?神典石。$|^獲得了額外的[\d,]+Gil作為隨機任務的獎勵。$') {
          $curBossHasClear = $true
          $pendingUnsealCheck = $null
        }
      }
      0x41 {
        if (-not $reLootRollStart.IsMatch($body) -and -not $reLootRollNum.IsMatch($body) -and -not $reLootPass.IsMatch($body)) {
          if ($unmatchedLoot.Count -lt 15) { $unmatchedLoot.Add("0x$('{0:X4}' -f $code) | $body") }
        }
      }
      0x2B {
        $mc = $reChannelAct.Match($body)
        if ($mc.Success -and -not $segIsPvp[$segId] -and ($hi -eq 0x0800 -or $hi -eq 0x1000 -or $hi -eq 0x1800)) {
          $csk = $mc.Groups[2].Value.Trim()
          if (-not $knownSkills.Contains($csk) -and -not $commonRoleSkills.Contains($csk) -and -not $lbSkills.Contains($csk) -and -not $sharedFallback.Contains($csk)) {
            [void]$possibleUnlistedLb.Add($csk)
          }
        }
        $m = if ($e.IsStart) { $reActionCast.Match($body) } else { $reActionExec.Match($body) }
        if ($m.Success) {
          $actor = $m.Groups[1].Value.Trim()
          $sk    = $m.Groups[2].Value.Trim()
          if ($actor -match '的幻體$') {
            $npcBase = $actor -replace '的幻體$', ''
            if (-not $trustNpcs.Contains($npcBase)) { [void]$unlistedTrustNpcs.Add($npcBase) }
          }
          if ($hi -eq 0x0800 -or $hi -eq 0x1000 -or $hi -eq 0x1800) {
            if ($pvpOnlySkills.Contains($sk)) { $segIsPvp[$segId] = $true }
            if (-not $e.IsStart) {
              $lastActByHi[$hi] = $sk
              $lastActMetaByHi[$hi] = @{ Skill = $sk; Ts = $ts; Seq = $scannedEntries }
              $lastFriendly = @{ Skill = $sk; Ts = $ts }
              if (-not $segIsPvp[$segId] -and $dotHotExpectedStatus.ContainsKey($sk)) {
                $dotHotCastCounts[$sk] = ($dotHotCastCounts[$sk] + 1)
                $recentDotHotCasts.Add(@{ Skill = $sk; Ts = $ts })
                if ($recentDotHotCasts.Count -gt 24) { $recentDotHotCasts.RemoveAt(0) }
              }
            }
            if ($segIsPvp[$segId]) {
              [void]$pvpSkillSet.Add($sk)
            } else {
              $key = "$segId|$actor"
              if (-not $segPlayers.ContainsKey($key)) { $segPlayers[$key] = New-Object System.Collections.Generic.HashSet[string] }
              [void]$segPlayers[$key].Add($sk)
              if ($sk -match '復活|復生|復甦|生辰|之甦' -and -not $reviveSkills.Contains($sk)) {
                [void]$unlistedRevives.Add($sk)
              }
            }
          } elseif ($hi -ge 0x4000) {
            if (-not $e.IsStart) { $lastActByHi[$hi] = $sk }
            [void]$petActors.Add($actor)
          }
        }
      }
      0x29 {
        if (-not $segIsPvp[$segId]) {
          if ($curDuty) { $curDutyHasDmg = $true }
          if ($inSealed -or ($curDuty -and $reBossDutyHtml.IsMatch($curDuty))) {
            if (-not $curBossActive) {
              $curBossActive = $true
              $curBossStartDt = [DateTimeOffset]::FromUnixTimeSeconds($ts).ToLocalTime().ToString('MM/dd HH:mm:ss')
              $curBossLastFile = $f.Name
              $curBossHasClear = $false; $curBossHasKill = $false; $curBossHasWipe = $false
            }
            if ($lastBossDmgTs -gt 0 -and ($ts - $lastBossDmgTs) -ge 55 -and ($ts - $lastBossDmgTs) -le 600) {
              $dtGap = [DateTimeOffset]::FromUnixTimeSeconds($ts).ToLocalTime().ToString('MM/dd HH:mm:ss')
              $longBossGaps.Add("$($f.Name) $dtGap | [$curDuty] gap=$($ts - $lastBossDmgTs)s (sealed=$inSealed)")
            }
            $lastBossDmgTs = $ts
          }
          if (($hi -eq 0x0800 -or $hi -eq 0x1000 -or $hi -eq 0x1800) -and (-not $reAutoDmg.IsMatch($body)) -and $reSkillDmg.IsMatch($body)) {
            $lm = $lastActMetaByHi[$hi]
            if (-not $lm -or ($ts - $lm.Ts) -gt 6) {
              $unattribDmgCount++
              if ($unattribSamples.Count -lt 8) { $unattribSamples.Add("DMG 0x$('{0:X4}' -f $code) | $body") }
            }
          }
        }
        if ($body.Contains('點傷害') -or $body.Contains('HP變成了1')) {
          if (-not $reAutoDmg.IsMatch($body)) {
            if ($reSkillDmg.IsMatch($body)) {
              if (-not $segIsPvp[$segId] -and ($hi -eq 0x0800 -or $hi -eq 0x1000 -or $hi -eq 0x1800) -and $lastActByHi.ContainsKey($hi)) {
                [void]$pveDmgSkills.Add($lastActByHi[$hi])
              }
            } elseif (-not $reHpToOne.IsMatch($body)) {
              if ($unmatchedDmg.Count -lt 15) { $unmatchedDmg.Add("0x$('{0:X4}' -f $code) | $body") }
            }
          }
        }
      }
      0x2D {
        if ($body.Contains('HP')) {
          $mp = $reProcHeal.Match($body)
          if ($mp.Success) {
            if (-not $segIsPvp[$segId] -and ($hi -eq 0x0800 -or $hi -eq 0x1000 -or $hi -eq 0x1800 -or $hi -eq 0x4000 -or $hi -eq 0x4800)) {
              [void]$pveProcHealSkills.Add($mp.Groups[2].Value.Trim())
            }
          } elseif ($reSkillHeal.IsMatch($body) -or $reAbsorbHeal.IsMatch($body)) {
            if (-not $segIsPvp[$segId] -and ($hi -eq 0x0800 -or $hi -eq 0x1000 -or $hi -eq 0x1800) -and $lastActMetaByHi.ContainsKey($hi)) {
              $meta = $lastActMetaByHi[$hi]
              if ($meta.Ts -eq $ts -and ($scannedEntries - $meta.Seq) -le 2) {
                $pveDirHealCounts[$meta.Skill] = ($pveDirHealCounts[$meta.Skill] + 1)
              }
            }
          } elseif ($body -notmatch '最大HP|MP') {
            if ($unmatchedHeal.Count -lt 15) { $unmatchedHeal.Add("0x$('{0:X4}' -f $code) | $body") }
          }
        }
      }
      { $_ -eq 0x2E -or $_ -eq 0x2F } {
        $mb = $reBuffApply.Match($body)
        if ($mb.Success -and -not $segIsPvp[$segId]) {
          $bn = $mb.Groups[2].Value.Trim()
          for ($ci = $recentDotHotCasts.Count - 1; $ci -ge 0; $ci--) {
            $rc = $recentDotHotCasts[$ci]
            if (($ts - $rc.Ts) -gt 2) { continue }
            $rsk = $rc.Skill
            if ($dotHotExpectedStatus[$rsk] -eq $bn) { [void]$dotHotMatched.Add($rsk) }
            if (-not $dotHotSeenBuffs.ContainsKey($rsk)) { $dotHotSeenBuffs[$rsk] = New-Object System.Collections.Generic.HashSet[string] }
            if ($dotHotSeenBuffs[$rsk].Count -lt 6) { [void]$dotHotSeenBuffs[$rsk].Add($bn) }
          }
          if ($bn -eq '復活' -and $lastFriendly -and ($ts - $lastFriendly.Ts) -le 3) {
            if (-not $reviveSkills.Contains($lastFriendly.Skill)) {
              [void]$unlistedRevives.Add($lastFriendly.Skill)
            }
          }
          if ($reEnemyMitHint.IsMatch($bn) -and -not $enemyMitSet.Contains($bn)) {
            [void]$unlistedEnemyMit.Add($bn)
          }
          if ($ev -eq 0x2E -and ($hi -eq 0x0800 -or $hi -eq 0x1000 -or $hi -eq 0x1800 -or $hi -eq 0x4000 -or $hi -eq 0x4800)) {
            if ($bn -notmatch '預備$|\[回\]$' -and $reMitBuffHint.IsMatch($bn) -and -not $mitBuffSet.Contains($bn) -and -not $nonMitBuffs.Contains($bn)) {
              [void]$unlistedMitBuffs.Add($bn)
            }
          }
        }
      }
      0x3A {
        if (-not $segIsPvp[$segId] -and $reKill.IsMatch($body)) {
          $curBossHasKill = $true
          if ($pendingUnsealCheck -and ($ts - $pendingUnsealCheck.Ts) -le 5) { $pendingUnsealCheck = $null }
        }
        if ($body -notmatch '察覺到了敵人的氣息|破壞了|敵人發起了攻擊|出現了\d*個?新敵人') {
          if (-not $reDeath.IsMatch($body) -and -not $reDeathNoKiller.IsMatch($body) -and -not $reFallen.IsMatch($body) -and -not $reKill.IsMatch($body) -and -not $reRevive.IsMatch($body)) {
            if ($unmatchedDeath.Count -lt 15) { $unmatchedDeath.Add("0x$('{0:X4}' -f $code) | $body") }
          }
        }
      }
    }
  }
}

# Static checks summary
$dupSkills = New-Object System.Collections.Generic.List[string]
foreach ($kv in $skillToJobs.GetEnumerator()) {
  if ($kv.Value.Count -gt 1) {
    $dupSkills.Add("$($kv.Key) => $($kv.Value -join ', ')")
  }
}

# Per-segment PvE player job & unlisted skill analysis
$unknownJobActors  = @{}
$unlistedByJob     = @{}
$missingCalibItems = New-Object System.Collections.Generic.HashSet[string]

foreach ($kv in $segPlayers.GetEnumerator()) {
  $parts = $kv.Key.Split('|', 2)
  $sId   = [int]$parts[0]
  $actor = $parts[1]
  if ($segIsPvp[$sId]) { continue }
  $base  = ($actor -split '@')[0] -replace '的幻體$', ''
  if ($trustNpcs.Contains($base)) { continue }

  $jobVotes = @{}
  foreach ($sk in $kv.Value) {
    if ($skillToJobs.ContainsKey($sk) -and $skillToJobs[$sk].Count -eq 1) {
      $jc = $skillToJobs[$sk][0]
      $jobVotes[$jc] = ($jobVotes[$jc] + 1)
    }
  }

  if ($jobVotes.Count -eq 0) {
    $meaningful = @($kv.Value | Where-Object { -not $commonRoleSkills.Contains($_) -and -not $lbSkills.Contains($_) })
    if ($meaningful.Count -gt 0) {
      if (-not $unknownJobActors.ContainsKey($actor)) { $unknownJobActors[$actor] = New-Object System.Collections.Generic.HashSet[string] }
      foreach ($ms in $meaningful) { [void]$unknownJobActors[$actor].Add($ms) }
    }
  } elseif ($jobVotes.Count -eq 1) {
    $jc = ($jobVotes.Keys | Select-Object -First 1)
    if ($JobFilter -and $jc -ne $JobFilter) { continue }
    $knownForJob = $jobSkillsMap[$jc]
    $hasCalib = $false
    foreach ($sk in $kv.Value) { if ($calibSkills.Contains($sk)) { $hasCalib = $true; break } }
    foreach ($sk in $kv.Value) {
      if (-not $hasCalib -and $noDirectDotHot.Contains($sk)) {
        [void]$missingCalibItems.Add("$jc => $sk")
      }
      if (-not $knownForJob.Contains($sk) -and -not $commonRoleSkills.Contains($sk) -and -not $lbSkills.Contains($sk) -and -not $sharedFallback.Contains($sk)) {
        if (-not $unlistedByJob.ContainsKey($jc)) { $unlistedByJob[$jc] = New-Object System.Collections.Generic.HashSet[string] }
        [void]$unlistedByJob[$jc].Add($sk)
      }
    }
  }
}

# Cross-job unlisted actions (automatically catches unlisted LB1/LB2/LB3, Role Actions, or Shared Skills!)
$unlistedSkillJobs = @{}
foreach ($kv in $unlistedByJob.GetEnumerator()) {
  foreach ($sk in $kv.Value) {
    if (-not $unlistedSkillJobs.ContainsKey($sk)) { $unlistedSkillJobs[$sk] = New-Object System.Collections.Generic.List[string] }
    $unlistedSkillJobs[$sk].Add($kv.Key)
  }
}
$crossJobCandidates = New-Object System.Collections.Generic.List[string]
foreach ($kv in ($unlistedSkillJobs.GetEnumerator() | Sort-Object Name)) {
  if ($kv.Value.Count -ge 2) {
    $crossJobCandidates.Add("$($kv.Key) => $(($kv.Value | Sort-Object) -join ', ')")
  }
}

# Pure-heal skills missing from NON_DMG_SKILLS (exact proc heals OR immediate 0x2B->0x2D hits >= 2 with 0 damage)
$pveHealCandidates = New-Object System.Collections.Generic.HashSet[string]
foreach ($hs in $pveProcHealSkills) { [void]$pveHealCandidates.Add($hs) }
foreach ($kv in $pveDirHealCounts.GetEnumerator()) { if ($kv.Value -ge 2) { [void]$pveHealCandidates.Add($kv.Key) } }

$unlistedNonDmg = New-Object System.Collections.Generic.List[string]
foreach ($hs in ($pveHealCandidates | Sort-Object)) {
  if (-not $pveDmgSkills.Contains($hs) -and -not $nonDmgSkills.Contains($hs) -and -not $knownPets.Contains($hs) -and -not $commonRoleSkills.Contains($hs) -and -not $lbSkills.Contains($hs)) {
    $unlistedNonDmg.Add($hs)
  }
}

Write-Host "Scanned entries: $scannedEntries"
Write-Host "=== STATIC CHECK: HALF-WIDTH MIDDLE DOT ($($halfDotWarns.Count)) ==="
$halfDotWarns | ForEach-Object { Write-Host $_ }
Write-Host "=== STATIC CHECK: DUPLICATE SKILLS ACROSS JOBS ($($dupSkills.Count)) ==="
$dupSkills | Sort-Object | ForEach-Object { Write-Host $_ }
Write-Host '=== DUTIES / PVP ==='
$duties | ForEach-Object { Write-Host $_ }
Write-Host '=== ZONE SYS ==='
$zoneSys | Sort-Object | ForEach-Object { Write-Host $_ }
Write-Host '=== UNMAPPED LOW CODES ==='
$unmappedCodes.GetEnumerator() | ForEach-Object { Write-Host "$($_.Key) => $($_.Value)" }
Write-Host "=== UNMATCHED LOOT ($($unmatchedLoot.Count)) ==="
$unmatchedLoot | ForEach-Object { Write-Host $_ }
Write-Host "=== UNMATCHED DMG ($($unmatchedDmg.Count)) ==="
$unmatchedDmg | ForEach-Object { Write-Host $_ }
Write-Host "=== UNMATCHED HEAL ($($unmatchedHeal.Count)) ==="
$unmatchedHeal | ForEach-Object { Write-Host $_ }
Write-Host "=== UNMATCHED DEATH ($($unmatchedDeath.Count)) ==="
$unmatchedDeath | ForEach-Object { Write-Host $_ }
Write-Host '=== UNKNOWN PETS ==='
foreach ($pa in ($petActors | Sort-Object)) { if (-not $knownPets.Contains($pa)) { Write-Host "UNKNOWN PET: $pa" } }
Write-Host '=== UNLISTED REVIVE / ENEMY MIT / FRIENDLY MIT BUFFS ==='
$unlistedRevives | Sort-Object | ForEach-Object { Write-Host "REVIVE: $_" }
$unlistedEnemyMit | Sort-Object | ForEach-Object { Write-Host "ENEMY_MIT: $_" }
$unlistedMitBuffs | Sort-Object | ForEach-Object { Write-Host "MIT_BUFF: $_" }
Write-Host "=== UNLISTED HEAL / NON-DMG SKILLS ($($unlistedNonDmg.Count)) ==="
if ($unlistedNonDmg.Count -gt 0) { Write-Host ($unlistedNonDmg -join '、') }
Write-Host "=== CROSS-JOB ACTIONS (POSSIBLE UNLISTED LB / ROLE / SHARED) ($($crossJobCandidates.Count)) ==="
$crossJobCandidates | ForEach-Object { Write-Host $_ }
Write-Host "=== POSSIBLE UNLISTED LB (正在發動) ($($possibleUnlistedLb.Count)) ==="
$possibleUnlistedLb | Sort-Object | ForEach-Object { Write-Host "LB_CANDIDATE: $_" }
Write-Host "=== SUSPICIOUS UNPAIRED UNSEAL / SEAL ($($suspiciousUnseal.Count)) ==="
$suspiciousUnseal | ForEach-Object { Write-Host $_ }
Write-Host "=== POSSIBLE UNLISTED SINGLE-BOSS DUTIES (NO SEAL & NOT IN RE_BOSS_DUTY) ($($unlistedBossDuties.Count)) ==="
$unlistedBossDuties | Sort-Object | ForEach-Object { Write-Host $_ }
Write-Host "=== LONG COMBAT GAPS IN BOSS/SEALED DUTY (>=55s) ($($longBossGaps.Count)) ==="
$longBossGaps | ForEach-Object { Write-Host $_ }
Write-Host "=== POSSIBLE MISSING DOT/HOT CALIBRATION ($($missingCalibItems.Count)) ==="
$missingCalibItems | Sort-Object | ForEach-Object { Write-Host $_ }
Write-Host "=== POSSIBLE UNLISTED TRUST NPCS ($($unlistedTrustNpcs.Count)) ==="
$unlistedTrustNpcs | Sort-Object | ForEach-Object { Write-Host $_ }
$dotHotMismatches = New-Object System.Collections.Generic.List[string]
foreach ($kv in ($dotHotCastCounts.GetEnumerator() | Sort-Object Name)) {
  if ($kv.Value -ge 2 -and (-not $dotHotMatched.Contains($kv.Key))) {
    $seen = if ($dotHotSeenBuffs.ContainsKey($kv.Key)) { ($dotHotSeenBuffs[$kv.Key] | Sort-Object) -join ', ' } else { '(none)' }
    $dotHotMismatches.Add("$($kv.Key) (casts=$($kv.Value), expected='$($dotHotExpectedStatus[$kv.Key])', seen=[$seen])")
  }
}
Write-Host "=== DOT/HOT STATUS NAME MISMATCH ($($dotHotMismatches.Count)) ==="
$dotHotMismatches | ForEach-Object { Write-Host $_ }
Write-Host "=== BOSS ENCOUNTERS WITHOUT CLEAR/KILL/WIPE ($($bossNoOutcomeList.Count)) ==="
$bossNoOutcomeList | ForEach-Object { Write-Host $_ }
Write-Host "=== UNATTRIBUTED PVE SKILL DMG (NO RECENT 0x2B >6s) ($unattribDmgCount) ==="
$unattribSamples | ForEach-Object { Write-Host $_ }
Write-Host '=== PLAYERS WITH NO MATCHED JOB (PVE) ==='
foreach ($kv in ($unknownJobActors.GetEnumerator() | Sort-Object Name)) {
  Write-Host "UNKNOWN JOB: $($kv.Key) => $(($kv.Value | Sort-Object | Select-Object -First 10) -join ', ')"
}
Write-Host '=== UNLISTED PVE SKILLS BY JOB (ALL SEGMENTS) ==='
$unlistedByJob.GetEnumerator() | Sort-Object Name | ForEach-Object {
  $list = ($_.Value | Sort-Object) -join '、'
  Write-Host "$($_.Key) ($($_.Value.Count)): $list"
}
