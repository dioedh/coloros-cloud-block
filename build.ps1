# coloros-cloud-block · 一键打包
# 静态检查直接调模块基线的 check.ps1（真源：dioedh/magisk-module-baseline），
# 打包仍走 build.py —— 保持单一打包器，本地包与 CI 产物逐字节一致、可复现。
# 版本号不在这里自动递增：CI 用的是 build.py，若本地自动 bump 会出现「同一提交、两个版本号」。
# 用法：.\build.ps1             检查 + 打包
#      .\build.ps1 -NoCheck    只打包
param(
  [switch]$NoCheck,
  [string]$BaselineRoot = 'D:\工作流目录\模块开发基线\模块基线'
)

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot

if (-not $NoCheck) {
  $check = Join-Path $BaselineRoot 'tools\check.ps1'
  if (-not (Test-Path -LiteralPath $check)) { throw "缺少基线静态检查：$check（用 -BaselineRoot 指定）" }
  & $check -Root $Root
  if ($LASTEXITCODE -ne 0) { throw '静态检查未通过，已中止打包。' }
}

python (Join-Path $Root 'build.py')
if ($LASTEXITCODE -ne 0) { throw '打包失败' }
