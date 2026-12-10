param(
  [switch]$NoBuild,     # 跳过重新打包，直接用现有 zip
  [switch]$NoHotload,   # 跳过热加载，只在当前设备状态上跑全量自检
  [string]$Serial = $env:CCB_SERIAL
)
# 云控模块发版流程：打包（含基线静态检查）→ 热加载 → 全量自检 → 交付说明（不推 GitHub）
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$buildDir = Join-Path $here 'build'
$adb = (Get-Command adb -ErrorAction SilentlyContinue).Source
if (-not $adb) { $adb = 'C:\Users\83845\platform-tools\adb.exe' }

if (-not (Test-Path -LiteralPath (Join-Path $buildDir 'module.prop'))) { throw "找不到模块源：$buildDir" }

# ---- 1. 打包 ----
if (-not $NoBuild) {
  Write-Host "===== 1/3 打包（先跑模块基线静态检查）=====" -ForegroundColor Cyan
  Push-Location $buildDir
  try { & (Join-Path $buildDir 'build.ps1') } finally { Pop-Location }
  if ($LASTEXITCODE -ne 0) { throw "打包失败（退出码 $LASTEXITCODE）" }
}

$z = Get-ChildItem -LiteralPath $here -Filter 'coloros-cloud-block-v*.zip' -File |
  Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $z) { throw "目录里没有 coloros-cloud-block-v*.zip" }
$zip = $z.FullName
$ver = ((Select-String -LiteralPath (Join-Path $buildDir 'module.prop') -Pattern '^version=').Line -replace 'version=', '').Trim()
if ($z.Name -notmatch [regex]::Escape($ver)) { throw "最新 zip（$($z.Name)）与 module.prop 版本（$ver）不一致" }

# ---- 2. 热加载（含 full 自检）----
$log = @()
if (-not $NoHotload) {
  Write-Host "`n===== 2/3 热加载 + 全量自检 =====" -ForegroundColor Cyan
  $hargs = @{ Src = $buildDir; Mode = 'full' }
  if ($Serial) { $hargs.Serial = $Serial }
  $t = @()
  & (Join-Path $here 'ccb-hotload.ps1') @hargs 2>&1 | Tee-Object -Variable t | Out-Host
  $log = $t
  if ($LASTEXITCODE -ne 0) { throw "热加载失败（退出码 $LASTEXITCODE）" }
}

# ---- 3. 自检结论（跳过热加载时现场再跑一遍）----
if ($NoHotload) {
  Write-Host "`n===== 3/3 全量自检 =====" -ForegroundColor Cyan
  $det = Join-Path $here 'tools\detect-all.ps1'
  if (-not (Test-Path -LiteralPath $det)) { throw "缺少 tools\detect-all.ps1" }
  $vargs = @{ Mode = 'full'; NoStatic = $true }
  if ($Serial) { $vargs.Serial = $Serial }
  $t = @()
  & $det @vargs 2>&1 | Tee-Object -Variable t | Out-Host
  $log = $t
}

$line = @($log | Select-String -Pattern 'OK=(\d+)\s+WARN=(\d+)\s+FAIL=(\d+)' | Select-Object -Last 1)
if ($line.Count -eq 0) { throw "自检输出里找不到结果行，判定为失败" }
$ok = [int]$line[0].Matches[0].Groups[1].Value
$warn = [int]$line[0].Matches[0].Groups[2].Value
$fail = [int]$line[0].Matches[0].Groups[3].Value
if ($fail -ne 0) { throw "全量自检未通过：OK=$ok WARN=$warn FAIL=$fail（未交付）" }

# ---- 交付说明 ----
$size = (Get-Item -LiteralPath $zip).Length
$md5 = (Get-FileHash -LiteralPath $zip -Algorithm MD5).Hash.ToLower()
$sha = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower()
Write-Host "`n===== 交付说明 =====" -ForegroundColor Green
Write-Host "版本：$ver"
Write-Host "包：$zip"
Write-Host ("大小：{0:N0} 字节" -f $size)
Write-Host "md5：$md5"
Write-Host "sha256：$sha"
Write-Host "自检：OK=$ok WARN=$warn FAIL=$fail"
Write-Host "说明：本地包待确认，未推 GitHub"
