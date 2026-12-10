# coloros-cloud-block 全面检测
# 依据骨架基线（dioedh/magisk-module-baseline）: tools\check.ps1 的静态判定 + detect-all.ps1 的分段范式
# 用法:
#   .\tools\detect-all.ps1                          # quick：静态 + 运行态
#   .\tools\detect-all.ps1 -Mode full                # 再加连通性实测
#   .\tools\detect-all.ps1 -StaticOnly               # 设备离线时只跑本地静态层
#   .\tools\detect-all.ps1 -NoStatic                 # 热加载后只验运行态
#   .\tools\detect-all.ps1 -Serial <序列号>
param(
    [string]$Serial = $env:CCB_SERIAL,
    [string]$Adb = '',
    [string]$Src = '',
    [string]$BaselineRoot = 'D:\工作流目录\模块开发基线',
    [ValidateSet('quick', 'full')][string]$Mode = 'quick',
    [switch]$NoStatic,
    [switch]$StaticOnly
)

$ErrorActionPreference = 'Continue'

$LocalRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Src)) { $Src = Join-Path $LocalRoot 'build' }
$Mod = '/data/adb/modules/coloros-cloud-block'
$Run = '/data/adb/coloros-cloud-block'
$Tmp = '/data/local/tmp'

# ---------- 结果收集 ----------
$script:ok = 0; $script:warn = 0; $script:fail = 0; $script:skip = 0
$script:issues = New-Object System.Collections.Generic.List[string]

function CHK([string]$lv, [string]$msg, [string]$detail = '') {
    $line = if ($detail) { "$msg ($detail)" } else { $msg }
    switch ($lv) {
        'FAIL' { Write-Output "[FAIL] $line"; $script:fail++; $script:issues.Add("[FAIL] $line") }
        'WARN' { Write-Output "[WARN] $line"; $script:warn++; $script:issues.Add("[WARN] $line") }
        'SKIP' { Write-Output "[SKIP] $line"; $script:skip++ }
        default { Write-Output "[ OK ] $line"; $script:ok++ }
    }
}

function Sec([string]$t) { Write-Output "`n---------- $t ----------" }

# ---------- adb 封装 ----------
# 内部一律用 $AdbExe：param 名 $Adb 与调用方常见的 $adb 大小写不同但同为一个变量名，
# 被 `& 脚本` 调用时会受父作用域影响变成空串，导致 adb 路径丢失。这里先落成独立变量并强校验。
$AdbExe = $Adb
if ([string]::IsNullOrWhiteSpace($AdbExe) -or -not (Test-Path -LiteralPath $AdbExe)) {
    $AdbExe = ''
    foreach ($cand in @('C:\Users\83845\platform-tools\adb.exe')) {
        if (Test-Path -LiteralPath $cand) { $AdbExe = $cand; break }
    }
    if ([string]::IsNullOrWhiteSpace($AdbExe)) {
        $app = Get-Command adb -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($app) { $AdbExe = $app.Source }
    }
}
if ([string]::IsNullOrWhiteSpace($AdbExe)) { $AdbExe = 'adb' }

function A([string]$c) { ((& $AdbExe '-s' $Serial 'shell' $c 2>&1) -join "`n").Trim() }
# 整条命令 base64 后交给 root shell 执行：su -c 只吃一个参数，
# 直接把带 | ; < > 的命令当 argv 传，元字符会被外层非 root shell 抢先解析（日志读不到就是这样）。
function AU([string]$c) {
    $b = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($c))
    ((& $AdbExe '-s' $Serial 'shell' "su -c 'echo $b|base64 -d|sh'" 2>&1) -join "`n").Trim()
}

# ---------- 本地文件工具 ----------
function LocalMd5([string]$p) {
    if (Test-Path -LiteralPath $p) { (Get-FileHash -LiteralPath $p -Algorithm MD5).Hash.ToLower() } else { '' }
}
function RemoteMd5([string]$p) {
    $r = AU "md5sum $p 2>/dev/null"
    if ($r -match '^([0-9a-f]{32})') { $Matches[1] } else { '' }
}
function ReadProp([string]$p) {
    $h = @{}
    if (-not (Test-Path -LiteralPath $p)) { return $h }
    foreach ($l in (Get-Content -LiteralPath $p -Encoding UTF8)) {
        if ($l -match '^\s*([A-Za-z0-9_.-]+)\s*=(.*)$') { $h[$Matches[1]] = $Matches[2].Trim() }
    }
    return $h
}

# ========== 1. 环境 / 设备 ==========
Sec '1. 环境 / 设备'
$deviceOk = $false
if (-not (Test-Path -LiteralPath $AdbExe)) { CHK 'FAIL' "adb 不存在: $AdbExe" }
else { CHK 'OK' "adb 就绪" }

if ($StaticOnly) {
    CHK 'SKIP' '设备检查（-StaticOnly）'
} else {
    if ([string]::IsNullOrWhiteSpace($Serial)) {
        $devs = & $AdbExe devices 2>$null | Select-Object -Skip 1 | Where-Object { $_ -match '\sdevice$' } |
            ForEach-Object { ($_ -split '\s+')[0] }
        $real = @($devs | Where-Object { $_ -notmatch '^(127\.0\.0\.1|emulator-)' })
        if ($real.Count -eq 1) { $Serial = $real[0] }
        elseif (@($devs).Count -eq 1) { $Serial = @($devs)[0] }
    }
    if ([string]::IsNullOrWhiteSpace($Serial)) {
        CHK 'FAIL' '未找到在线设备（多设备时用 -Serial 指定）'
    } else {
        $model = A 'getprop ro.product.model'
        $rel = A 'getprop ro.build.version.release'
        if ($model) { $deviceOk = $true; CHK 'OK' "设备在线: $model / Android $rel / $Serial" }
        else { CHK 'FAIL' "设备无响应: $Serial" }
        if ($deviceOk) {
            $who = AU 'id'
            if ($who -match 'uid=0') { CHK 'OK' 'root 可用 (su)' } else { CHK 'FAIL' "su 不可用: $who"; $deviceOk = $false }
        }
    }
}

# ========== 2. 静态结构（骨架 check.ps1） ==========
Sec '2. 静态结构（骨架基线）'
if ($NoStatic) {
    CHK 'SKIP' '静态结构检查（-NoStatic）'
} else {
    $checkPs1 = Join-Path $BaselineRoot '模块基线\tools\check.ps1'
    if (-not (Test-Path -LiteralPath $checkPs1)) {
        CHK 'FAIL' "找不到骨架检查器: $checkPs1"
    } elseif (-not (Test-Path -LiteralPath (Join-Path $Src 'module.prop'))) {
        CHK 'FAIL' "源目录缺 module.prop: $Src"
    } else {
        $raw = & $checkPs1 -Root $Src 2>&1
        $exit = $LASTEXITCODE
        foreach ($l in $raw) {
            $s = "$l".Trim()
            if ($s -match '^\[FAIL\]\s*(.+)$') { CHK 'FAIL' "静态: $($Matches[1])" }
            elseif ($s -match '^\[WARN\]\s*(.+)$') { CHK 'WARN' "静态: $($Matches[1])" }
            elseif ($s -match '^\[ OK \]\s*(.+)$') { CHK 'OK' "静态: $($Matches[1])" }
        }
        if ($exit -ne 0 -and -not ($raw | Where-Object { "$_" -match '^\[FAIL\]' })) {
            CHK 'FAIL' "骨架检查器退出码 $exit 但无 FAIL 行"
        }
    }
}

# ========== 3. 代码层（本地静态死代码 / 卫生） ==========
Sec '3. 代码层（本地源码）'
$srcFiles = @('service.sh', 'detect.sh', 'ccb-guard.sh', 'ccb-promote.sh', 'uninstall.sh', 'action.sh', 'customize.sh')
$present = @($srcFiles | Where-Object { Test-Path -LiteralPath (Join-Path $Src $_) })
if ($present.Count -eq 0) {
    CHK 'FAIL' "源目录里没有任何脚本: $Src"
} else {
    $texts = $present | ForEach-Object { Get-Content -LiteralPath (Join-Path $Src $_) -Raw }
    $allText = ($texts -join "`n")
    $allFiles = @($present | ForEach-Object { Join-Path $Src $_ }) + @(Join-Path $Src 'config.conf')

    # 3.1 死函数：定义后全文再无引用
    $defs = [regex]::Matches($allText, '(?m)^([A-Za-z_][A-Za-z0-9_]*)\s*\(\)') |
        ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    $deadFn = @()
    foreach ($fn in $defs) {
        $n = ([regex]::Matches($allText, "(?m)(^|[^A-Za-z0-9_])$([regex]::Escape($fn))([^A-Za-z0-9_]|$)")).Count
        if ($n -le 1) { $deadFn += $fn }
    }
    if ($deadFn.Count -eq 0) { CHK 'OK' "无死函数（$($defs.Count) 个定义全被引用）" }
    else { CHK 'FAIL' "死函数 $($deadFn.Count) 个: $($deadFn -join ', ')" }

    # 3.2 死变量：大写全局变量只在定义处出现
    $vars = [regex]::Matches($allText, '(?m)^([A-Z][A-Z0-9_]*)\s*=') |
        ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
    $deadVar = @()
    foreach ($v in $vars) {
        $n = ([regex]::Matches($allText, "(?m)(^|[^A-Za-z0-9_])$([regex]::Escape($v))([^A-Za-z0-9_]|$)")).Count
        if ($n -le 1) { $deadVar += $v }
    }
    if ($deadVar.Count -eq 0) { CHK 'OK' "无未使用变量（$($vars.Count) 个全被读取）" }
    else { CHK 'FAIL' "未使用变量 $($deadVar.Count) 个: $($deadVar -join ', ')" }

    # 3.3 关键函数不能丢
    $svc = Join-Path $Src 'service.sh'
    $missing = @()
    if (Test-Path -LiteralPath $svc) {
        $st = Get-Content -LiteralPath $svc -Raw
        foreach ($fn in @('jump_unique', 'resolve6', 'apply_uid_rules', 'daemon_alive', 'quick_guard')) {
            if ($st -notmatch "(?m)^$([regex]::Escape($fn))\s*\(\)") { $missing += $fn }
        }
        if ($missing.Count -eq 0) { CHK 'OK' 'service.sh 关键函数齐全（5/5）' }
        else { CHK 'FAIL' "service.sh 缺关键函数: $($missing -join ', ')" }
    } else { CHK 'FAIL' 'service.sh 不存在' }

    # 3.4 文本卫生：CRLF / BOM
    $crlf = 0; $bom = 0
    foreach ($f in ($allFiles | Where-Object { Test-Path -LiteralPath $_ })) {
        $b = [IO.File]::ReadAllBytes($f)
        for ($i = 1; $i -lt $b.Length; $i++) { if ($b[$i] -eq 10 -and $b[$i - 1] -eq 13) { $crlf++ } }
        if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { $bom++ }
    }
    if ($crlf -eq 0) { CHK 'OK' '无 CRLF' } else { CHK 'FAIL' "存在 CRLF $crlf 处" }
    if ($bom -eq 0) { CHK 'OK' '无 BOM' } else { CHK 'FAIL' "带 BOM 文件 $bom 个" }

    # 3.5 WebUI 已移除
    $wr = ([regex]::Matches($allText, 'webroot')).Count
    if ($wr -eq 0) { CHK 'OK' '代码无 webroot 引用' } else { CHK 'FAIL' "代码仍引用 webroot $wr 处" }

    # 3.6 只报告：已注释代码行、跨文件重名函数
    $commented = ($present | ForEach-Object {
        (Select-String -LiteralPath (Join-Path $Src $_) -Pattern '^\s*#\s*(if |for |while |fi$|done$|then$|else$|esac$|echo |return |local |[A-Za-z_][A-Za-z0-9_]*=)' -AllMatches).Count
    } | Measure-Object -Sum).Sum
    Write-Output "        疑似注释掉的代码行: $([int]$commented)"
    $dupFn = ($present | ForEach-Object {
        [regex]::Matches((Get-Content -LiteralPath (Join-Path $Src $_) -Raw), '(?m)^([A-Za-z_][A-Za-z0-9_]*)\s*\(\)') |
            ForEach-Object { $_.Groups[1].Value }
    }) | Group-Object | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name }
    Write-Output "        跨文件重名函数: $(if ($dupFn) { $dupFn -join ', ' } else { '无' })"
}

# ========== 4. 安装一致性 ==========
if (-not $deviceOk) {
    Sec '4. 安装一致性'
    CHK 'SKIP' '设备离线，跳过安装/运行态检查'
} else {
    Sec '4. 安装一致性'
    if ((AU "test -d $Mod && echo yes") -eq 'yes') { CHK 'OK' "模块目录存在" } else { CHK 'FAIL' "模块目录缺失: $Mod" }
    if ((AU "test -f $Mod/disable && echo yes") -eq 'yes') { CHK 'FAIL' '模块被禁用（存在 disable 标志）' } else { CHK 'OK' '模块已启用' }

    foreach ($f in @('module.prop', 'config.conf', 'service.sh', 'detect.sh', 'ccb-guard.sh', 'ccb-promote.sh', 'uninstall.sh', 'action.sh')) {
        if ((AU "test -f $Mod/$f && echo yes") -eq 'yes') { CHK 'OK' "存在 $f" } else { CHK 'FAIL' "缺失 $f" }
    }
    foreach ($f in @('service.sh', 'detect.sh', 'ccb-guard.sh', 'ccb-promote.sh', 'uninstall.sh', 'action.sh')) {
        $perm = AU "stat -c '%a' $Mod/$f 2>/dev/null"
        if ($perm -eq '755') { CHK 'OK' "$f 权限 755" } else { CHK 'FAIL' "$f 权限异常: '$perm'" }
    }
    if ((AU "test -s $Mod/config.conf && echo yes") -eq 'yes') { CHK 'OK' 'config.conf 非空' } else { CHK 'FAIL' 'config.conf 空或缺失' }
    if ((AU "test -d $Mod/webroot && echo yes") -eq 'yes') { CHK 'FAIL' '仍存在 webroot 目录' } else { CHK 'OK' '无 webroot 目录' }
    $tmpn = AU "ls $Mod/*.tmp 2>/dev/null | wc -l | tr -d ' '"
    if ($tmpn -eq '0') { CHK 'OK' '无 .tmp 残留' } else { CHK 'FAIL' ".tmp 残留 $tmpn 个" }

    # 版本一致性：设备 vs 本地源
    $devVer = AU "sed -n 's/^version=//p' $Mod/module.prop 2>/dev/null | head -n1"
    $devCode = AU "sed -n 's/^versionCode=//p' $Mod/module.prop 2>/dev/null | head -n1"
    $lp = ReadProp (Join-Path $Src 'module.prop')
    if ($lp.ContainsKey('version')) {
        if ($devVer -eq $lp['version']) { CHK 'OK' "设备版本与本地一致: $devVer / $devCode" }
        else { CHK 'FAIL' "版本不一致 设备=$devVer 本地=$($lp['version'])" }
    }
    if ($lp.ContainsKey('versionCode') -and $devCode -ne $lp['versionCode']) {
        CHK 'FAIL' "versionCode 不一致 设备=$devCode 本地=$($lp['versionCode'])"
    }

    # 数据目录
    if ((AU "test -d $Run && echo yes") -eq 'yes') { CHK 'OK' "数据目录存在: $Run" } else { CHK 'FAIL' "数据目录缺失: $Run" }
    $dn = AU "ls $Run 2>/dev/null | wc -l | tr -d ' '"
    if ([int]$dn -ge 20) { CHK 'OK' "数据目录 $dn 个文件" } else { CHK 'WARN' "数据目录文件偏少: $dn" }
    $resid = AU "ls -d /data/adb/ccb-* /data/adb/ccb.conf.lf /data/adb/ccb.guard.cfg /data/adb/ccb.log /data/adb/ccb.log.1 2>/dev/null | wc -l | tr -d ' '"
    if ($resid -eq '0') { CHK 'OK' '/data/adb 根目录无旧状态残留' } else { CHK 'FAIL' "根目录旧状态残留 $resid 项" }
}

# ========== 5. 文件一致性（本地 vs 设备） ==========
if (-not $deviceOk) {
    Sec '5. 文件一致性'
    CHK 'SKIP' '设备离线'
} else {
    Sec '5. 文件一致性'
    $diff = 0; $same = 0
    foreach ($f in @('module.prop', 'config.conf', 'service.sh', 'detect.sh', 'ccb-guard.sh', 'ccb-promote.sh', 'uninstall.sh', 'action.sh')) {
        $local = Join-Path $Src $f
        if (-not (Test-Path -LiteralPath $local)) { continue }
        $lm = LocalMd5 $local
        $rm = RemoteMd5 "$Mod/$f"
        if ($lm -and $lm -eq $rm) { $same++ } else { $diff++; CHK 'FAIL' "$f MD5 不一致 本地=$($lm.Substring(0,8)) 设备=$(if($rm){$rm.Substring(0,8)}else{'缺失'})" }
    }
    if ($diff -eq 0) { CHK 'OK' "本地与设备 $same 个文件 MD5 全一致" }
}

# ========== 6. 进程 ==========
if (-not $deviceOk) {
    Sec '6. 进程'
    CHK 'SKIP' '设备离线'
} else {
    Sec '6. 进程'
    $rp = AU ('p=$(cat ' + $Tmp + '/ccb-refresh.pid 2>/dev/null); [ -n "$p" ] && kill -0 $p 2>/dev/null && echo $p')
    if ($rp) { CHK 'OK' "刷新循环在跑 pid=$rp" } else { CHK 'FAIL' '刷新循环未运行' }
    $dn2 = AU "ps -A -o ARGS 2>/dev/null | grep -c 'detect[.]sh'"
    if ($dn2 -eq '1') { CHK 'OK' '侦察进程唯一' } elseif ($dn2 -eq '0') { CHK 'FAIL' '侦察进程未运行' } else { CHK 'FAIL' "侦察进程 $dn2 个（应为 1）" }
    $gn = AU "ps -A -o ARGS 2>/dev/null | grep -c 'ccb-guard[.]sh'"
    if ([int]$gn -ge 1) { CHK 'OK' "守护进程在跑 ($gn)" } else { CHK 'FAIL' '守护进程未运行' }
    $vn = AU "ps -A -o ARGS 2>/dev/null | grep -c 'ccb-volkey[.]sh'"
    if ($vn -eq '0') { CHK 'OK' '无常驻音量监听' } else { CHK 'FAIL' "存在 ccb-volkey 进程 $vn 个" }
    if ((AU "test -e $Tmp/ccb-volkey.fifo && echo yes") -eq 'yes') { CHK 'FAIL' '存在旧版 volkey FIFO' } else { CHK 'OK' '无旧版 volkey FIFO' }
    $sn = AU "ps -A -o ARGS 2>/dev/null | grep -c '[c]cb-snap-loop'"
    if ($sn -eq '0') { CHK 'OK' '无快照循环残留' } else { CHK 'FAIL' "快照循环残留 $sn" }
}

# ========== 7. 内核规则 ==========
if (-not $deviceOk) {
    Sec '7. 内核规则'
    CHK 'SKIP' '设备离线'
} else {
    Sec '7. 内核规则'
    foreach ($ch in @('ccb_out', 'ccb_in', 'ccb_uid', 'ccb_detect')) {
        if ((AU "iptables -w 5 -n -L $ch >/dev/null 2>&1 && echo y") -eq 'y') { CHK 'OK' "$ch 链存在" } else { CHK 'FAIL' "$ch 链缺失" }
    }
    $oj = AU "iptables -w 5 -S OUTPUT | grep -c -- '-j ccb_out'"
    if ($oj -eq '1') { CHK 'OK' 'OUTPUT 跳转唯一' } else { CHK 'FAIL' "OUTPUT 跳转 $oj 条（应为 1）" }
    $ij = AU "iptables -w 5 -S INPUT | grep -c -- '-j ccb_in'"
    if ($ij -eq '1') { CHK 'OK' 'INPUT 跳转唯一' } else { CHK 'FAIL' "INPUT 跳转 $ij 条（应为 1）" }
    $pos = AU "iptables -w 5 -S OUTPUT | grep -n -- '-j ccb_out' | head -n1 | cut -d: -f1"
    Write-Output "        OUTPUT 跳转位置: 第 $pos 条（不要求首位，需给加速模块让路）"
    $out = AU "iptables -w 5 -S ccb_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)'"
    $inn = AU "iptables -w 5 -S ccb_in 2>/dev/null | grep -cE -- '-j (DROP|REJECT)'"
    Write-Output "        出站 $out 条 / 入站 $inn 条"
    if ([int]$out -ge 1) { CHK 'OK' "出站规则非空 ($out)" } else { CHK 'FAIL' '出站规则为空' }
    if ($inn -eq $out) { CHK 'OK' "入站与出站同数 ($inn)" } else { CHK 'FAIL' "入站 $inn ≠ 出站 $out" }
    $ips4 = AU "grep -vc ':' $Run/ips 2>/dev/null"
    $ips6 = AU "grep -c ':' $Run/ips 2>/dev/null"
    if (-not $ips4) { $ips4 = 0 }
    if (-not $ips6) { $ips6 = 0 }
    Write-Output "        IP 表: v4 $ips4 / v6 $ips6"
    if ([int]$out -ge [int]$ips4) { CHK 'OK' "v4 覆盖 $out/$ips4" } else { CHK 'FAIL' "v4 覆盖不足 $out/$ips4" }
    if ((AU "ip6tables -w 5 -n -L ccb6_out >/dev/null 2>&1 && echo y") -eq 'y') { CHK 'OK' 'ccb6_out 链存在' } else { CHK 'FAIL' 'ccb6_out 链缺失' }
    $v6j = AU "ip6tables -w 5 -S OUTPUT | grep -c -- '-j ccb6_out'"
    if ($v6j -eq '1') { CHK 'OK' 'v6 OUTPUT 跳转唯一' } else { CHK 'FAIL' "v6 OUTPUT 跳转 $v6j 条" }
}

# ========== 8. 状态 / 日志 ==========
if (-not $deviceOk) {
    Sec '8. 状态 / 日志'
    CHK 'SKIP' '设备离线'
} else {
    Sec '8. 状态 / 日志'
    foreach ($k in @('updated', 'v4_rules', 'v6_rules', 'uid_rules', 'detect')) {
        $c = AU "grep -c '^$k=' $Run/status 2>/dev/null"
        if ($c -eq '1') { CHK 'OK' "status 含 $k" } else { CHK 'FAIL' "status 缺 $k" }
    }
    $upd = AU "sed -n 's/^updated=//p' $Run/status 2>/dev/null | head -n1"
    Write-Output "        最近刷新: $upd"
    $det = AU "sed -n 's/^detect=//p' $Run/status 2>/dev/null | head -n1"
    if ($det -eq '1') { CHK 'OK' '动态侦察已开启' } else { CHK 'WARN' "detect=$det（非开启）" }
    $dyn = AU "sed -n 's/^dyn_total=//p' $Run/status 2>/dev/null | head -n1"
    if ([int]$dyn -gt 0) { CHK 'OK' "动态封锁记录 $dyn 条" } else { CHK 'FAIL' '动态封锁记录为 0' }
    $logLines = AU "wc -l < $Run/log 2>/dev/null | tr -d ' '"
    if ([int]$logLines -ge 1) { CHK 'OK' "日志在写 ($logLines 行)" } else { CHK 'FAIL' '日志空' }
    $logSize = AU "stat -c '%s' $Run/log 2>/dev/null"
    if ($logSize -and [int]$logSize -le 131072) { CHK 'OK' "日志未超上限 ($logSize B)" } else { CHK 'FAIL' "日志超上限或缺失: '$logSize'" }
}

# ========== 9. 操作按钮 ==========
if (-not $deviceOk) {
    Sec '9. 操作按钮'
    CHK 'SKIP' '设备离线'
} else {
    Sec '9. 操作按钮'
    $keep = AU "cat $Run/promo 2>/dev/null"
    $null = AU "sh $Mod/action.sh promo on >/dev/null 2>&1"
    $act = AU "CCB_NO_KEY=1 sh $Mod/action.sh 2>/dev/null"
    if ($act -match '(?m)^跳转开关:') { CHK 'OK' '输出含跳转开关行' } else { CHK 'FAIL' '输出缺跳转开关行' }
    if ($act -match '(?m)^等键:') { CHK 'OK' '输出含等键行' } else { CHK 'FAIL' '输出缺等键行' }
    if ($act -match '(?m)^地址:') { CHK 'OK' '输出含地址行' } else { CHK 'FAIL' '输出缺地址行' }
    if ($act -match '自动化模式') { CHK 'OK' '自动化下不弹浏览器' } else { CHK 'FAIL' '自动化下仍会弹浏览器' }
    if ($act -match '(?m)^地址:.*tab=repositories') { CHK 'OK' '地址是仓库列表' } else { CHK 'FAIL' '地址不是仓库列表' }
    $null = AU "sh $Mod/action.sh promo off >/dev/null 2>&1"
    $off = AU "cat $Run/promo 2>/dev/null"
    if ($off -eq '0') { CHK 'OK' '跳转开关可关闭' } else { CHK 'FAIL' "开关关不上: $off" }
    $null = AU "sh $Mod/action.sh promo on >/dev/null 2>&1"
    $on = AU "cat $Run/promo 2>/dev/null"
    if ($on -eq '1') { CHK 'OK' '跳转开关可开启' } else { CHK 'FAIL' "开关开不了: $on" }
    if ($keep -eq '0') { $null = AU "sh $Mod/action.sh promo off >/dev/null 2>&1" }
}

# ========== 10. 连通性（full） ==========
if ($Mode -eq 'full') {
    if (-not $deviceOk) {
        Sec '10. 连通性'
        CHK 'SKIP' '设备离线'
    } else {
        Sec '10. 连通性'
        # Android 默认路由在 per-interface 表，ip route 默认只读 main 表会恒为 0
        $rt = AU "ip route show table all 2>/dev/null | grep -c 'default'"
        if ([int]$rt -ge 1) { CHK 'OK' "默认路由存在 ($rt)" } else { CHK 'FAIL' '默认路由缺失' }
        $ping = AU "ping -c 1 -W 3 223.5.5.5 >/dev/null 2>&1 && echo y || echo n"
        if ($ping -eq 'y') { CHK 'OK' '外网可达' } else { CHK 'FAIL' '外网不可达' }
        $first = AU "sed -n '1p' $Run/ips 2>/dev/null"
        if ($first) {
            $p2 = AU "ping -c 1 -W 2 $first >/dev/null 2>&1 && echo y || echo n"
            if ($p2 -eq 'n') { CHK 'OK' "被拦 IP 不可达 ($first)" } else { CHK 'FAIL' "被拦 IP 仍可达 ($first)" }
        } else { CHK 'SKIP' '被拦 IP 实测（IP 表为空）' }
    }
} else {
    Sec '10. 连通性'
    CHK 'SKIP' '连通性实测（-Mode full 才跑）'
}

# ========== 汇总 ==========
Write-Output ''
Write-Output '========== 汇总 =========='
Write-Output ("OK={0}  WARN={1}  FAIL={2}  SKIP={3}  （模式 {4}）" -f $script:ok, $script:warn, $script:fail, $script:skip, $Mode)
if ($script:fail -gt 0) {
    Write-Output '--- 问题清单 ---'
    $script:issues | ForEach-Object { Write-Output $_ }
}
if ($script:fail -gt 0) { exit 1 } else { exit 0 }
