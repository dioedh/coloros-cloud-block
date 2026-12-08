# coloros-cloud-block 设备端自检（薄壳：内联执行 ccb-check.sh，断言只有一份）
# 用法：pwsh -File ccb-verify.ps1              # quick
#       pwsh -File ccb-verify.ps1 -Mode full   # 含连通性实测
#       $env:CCB_SERIAL='xxx'; pwsh -File ccb-verify.ps1
# 说明：断言全部由 ccb-check.sh 维护，本文件不重复实现任何判定，避免与模块结构漂移。
param(
  [ValidateSet('quick', 'full')][string]$Mode = 'quick',
  [string]$Serial = $env:CCB_SERIAL
)
$ErrorActionPreference = 'Stop'
$adb = (Get-Command adb -ErrorAction SilentlyContinue).Source
if (-not $adb) { $adb = 'C:\Users\83845\platform-tools\adb.exe' }

# 多设备环境（真机 + 模拟器）不指定序列号时 adb 会直接失败，默认选中唯一的真机
if (-not $Serial) {
  $devs = & $adb devices 2>$null | Select-Object -Skip 1 | Where-Object { $_ -match '\sdevice$' } |
    ForEach-Object { ($_ -split '\s+')[0] }
  $real = @($devs | Where-Object { $_ -notmatch '^(127\.0\.0\.1|emulator-)' })
  if ($real.Count -eq 1) { $Serial = $real[0] }
  elseif (@($devs).Count -eq 1) { $Serial = @($devs)[0] }
  else { throw "检测到多台设备（$($devs -join ', ')），请用 -Serial 或 CCB_SERIAL 指定" }
}

$sh = Join-Path $PSScriptRoot 'ccb-check.sh'
if (-not (Test-Path -LiteralPath $sh)) { throw "找不到自检脚本：$sh" }

# 整份脚本 base64 内联送到设备执行，不在设备上留文件
$b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($sh))
$remote = 'echo ' + $b64 + ' | base64 -d > /data/local/tmp/ccb-check-run.sh; ' +
          'sh /data/local/tmp/ccb-check-run.sh ' + $Mode + '; e=$?; ' +
          'rm -f /data/local/tmp/ccb-check-run.sh; exit $e'

Write-Host "设备：$Serial  模式：$Mode  断言源：ccb-check.sh"
$out = & $adb -s $Serial shell "su -c '$remote'" 2>&1
$code = $LASTEXITCODE
$out | ForEach-Object { $_ }

$fail = @($out | Select-String -Pattern '^FAIL ').Count
$pass = @($out | Select-String -Pattern '^PASS ').Count
$skip = @($out | Select-String -Pattern '^SKIP ').Count
Write-Host ''
if ($code -eq 0 -and $fail -eq 0) {
  Write-Host "结论：无缺陷（PASS=$pass SKIP=$skip）" -ForegroundColor Green
  exit 0
}
Write-Host "结论：存在 FAIL（PASS=$pass FAIL=$fail SKIP=$skip）" -ForegroundColor Red
exit 1
