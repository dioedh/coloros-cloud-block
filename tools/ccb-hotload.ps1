param(
  [string]$Zip,          # 可选：指定 zip
  [string]$Src,          # 可选：指定源目录
  [string]$Serial,       # 可选：指定设备序列号（多设备环境必须给，否则 adb 报 more than one device）
  [switch]$Rollback,     # 回到上一次热加载前的备份
  [switch]$NoCheck,      # 跳过结尾测试
  [ValidateSet('quick','full')][string]$Mode = 'quick',  # 测试级别：quick=静态+健康，full=再加功能回归
  [switch]$FullTest,     # 兼容旧用法，等价 -Mode full
  [switch]$Quick         # 兼容旧用法，等价 -Mode quick
)
if ($FullTest) { $Mode = 'full' }
if ($Quick) { $Mode = 'quick' }
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$adb = (Get-Command adb -ErrorAction SilentlyContinue).Source
if (-not $adb) { $adb = 'C:\Users\83845\platform-tools\adb.exe' }
$enc = New-Object System.Text.UTF8Encoding($false)
$REMOTE = '/data/local/tmp/ccb-src'
# 本机常同时连着真机与多个模拟器，未指定 -Serial 时 adb 会因多设备直接失败。
# 默认取唯一一台状态为 device 的真机（序列号非 IP/emulator），避免每次都要手填。
if (-not $Serial) {
  $devs = & $adb devices 2>$null | Select-Object -Skip 1 | Where-Object { $_ -match '\sdevice$' } |
    ForEach-Object { ($_ -split '\s+')[0] }
  $real = $devs | Where-Object { $_ -notmatch '^(127\.0\.0\.1|emulator-)' }
  if ($real.Count -eq 1) { $Serial = $real }
  elseif ($devs.Count -eq 1) { $Serial = $devs }
  else { throw "检测到多台设备（$($devs -join ', ')），请用 -Serial 指定" }
}
$devArg = @('-s', $Serial)
function Adb([string[]]$a) { & $adb @devArg @a }
function Su([string]$cmd) { & $adb @devArg shell su -c $cmd }
Write-Host "设备：$Serial"

# ---- 自动选源：-Zip > -Src > 构建目录 ccb-build（源码优先）> 本目录最新 zip ----
$tmp = $null
function NewestZip([string]$dir) {
  Get-ChildItem -LiteralPath $dir -Filter 'coloros-cloud-block-v*.zip' -File -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
}
if ($Rollback) {
  # 回滚不需要源
} elseif ($Zip) {
  if (-not (Test-Path -LiteralPath $Zip)) { throw "zip 不存在：$Zip" }
  $tmp = Join-Path $env:TEMP ("ccb-hotload-" + [guid]::NewGuid().ToString('N').Substring(0,8))
  Expand-Archive -LiteralPath $Zip -DestinationPath $tmp -Force
  $Src = $tmp
  Write-Host "源：$Zip"
} elseif ($Src) {
  Write-Host "源：$Src"
} else {
  $buildDir = Join-Path $here 'build'
  $z = NewestZip $here
  if (Test-Path -LiteralPath $buildDir) {
    $Src = $buildDir
    Write-Host "源：$buildDir（构建目录优先）"
  } elseif ($z) {
    $tmp = Join-Path $env:TEMP ("ccb-hotload-" + [guid]::NewGuid().ToString('N').Substring(0,8))
    Expand-Archive -LiteralPath $z.FullName -DestinationPath $tmp -Force
    $Src = $tmp
    Write-Host "源：$($z.FullName)（$($z.LastWriteTime.ToString('MM-dd HH:mm'))）"
  } else {
    throw "找不到模块源：既没有 ccb-build，也没有 coloros-cloud-block-v*.zip"
  }
}

$files = @('module.prop','config.conf','service.sh','detect.sh','ccb-guard.sh','ccb-promote.sh','uninstall.sh','action.sh','customize.sh','README.md','CHANGELOG.md','DISCLAIMER.md','skip_mount')
if (-not $Rollback) {
  if (-not (Test-Path -LiteralPath $Src)) { throw "源目录不存在：$Src" }
  Adb @('shell', "mkdir -p $REMOTE") | Out-Null
  foreach ($f in $files) {
    $local = Join-Path $Src $f
    if (-not (Test-Path -LiteralPath $local)) { throw "源里缺文件：$f" }
    Adb @('push', $local, "$REMOTE/$f") | Out-Null
  }
  Write-Host "已推送 $($files.Count) 个文件 → $REMOTE"
}

$hl = Join-Path $here 'hotload.sh'
if (-not (Test-Path -LiteralPath $hl)) { throw "缺少 hotload.sh（要和 ccb-hotload.ps1 放在同一目录）" }
$hlSend = Join-Path $here 'hotload.send.sh'
[IO.File]::WriteAllText($hlSend, (([IO.File]::ReadAllText($hl)) -replace "`r`n", "`n"), $enc)
Adb @('push', $hlSend, '/data/local/tmp/ccb-hotload.sh') | Out-Null

if ($Rollback) {
  Write-Host "回滚中（不重启）..." -ForegroundColor Yellow
  Su "sh /data/local/tmp/ccb-hotload.sh rollback" 2>&1 | ForEach-Object { Write-Host $_ }
} else {
  Write-Host "热加载中（不要拔线）..." -ForegroundColor Yellow
  Su "sh /data/local/tmp/ccb-hotload.sh $REMOTE" 2>&1 | ForEach-Object { Write-Host $_ }
}

if (-not $NoCheck) {
  $ts = Join-Path $here 'ccb-check.sh'
  if (-not (Test-Path -LiteralPath $ts)) { throw "缺少 ccb-check.sh（要和 ccb-hotload.ps1 放在同一目录）" }
  $tsSend = Join-Path $here 'ccb-check.send.sh'
  [IO.File]::WriteAllText($tsSend, (([IO.File]::ReadAllText($ts)) -replace "`r`n", "`n"), $enc)
  Adb @('push', $tsSend, '/data/local/tmp/ccb-check.sh') | Out-Null
  Write-Host "`n===== 模块自检（$Mode）=====" -ForegroundColor Cyan
  Su "sh /data/local/tmp/ccb-check.sh $Mode" 2>&1 | ForEach-Object { Write-Host $_ }
  if ($LASTEXITCODE -ne 0) { Write-Host "自检有 FAIL 项，见上" -ForegroundColor Red }
}

if ($tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
