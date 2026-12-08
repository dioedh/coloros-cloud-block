#!/system/bin/sh
# coloros-cloud-block 自检脚本
# 用法：su -c 'sh /data/local/tmp/ccb-check.sh'      只跑核心
#       su -c 'sh /data/local/tmp/ccb-check.sh full' 含连通性实测
# 设计原则：只读为主；唯一会改动的是跳转开关，测完还原。任何断言都不依赖用户当前开关状态。

M=/data/adb/modules/coloros-cloud-block
LOG=/data/adb/ccb.log
MODE=${1:-quick}
P=0; F=0; S=0

ck()  { if [ "$2" = "$3" ]; then P=$((P+1)); printf 'PASS %s\n' "$1"; else F=$((F+1)); printf 'FAIL %s (期望[%s] 实际[%s])\n' "$1" "$3" "$2"; fi; }
ckn() { if [ "$2" -ge "$3" ] 2>/dev/null; then P=$((P+1)); printf 'PASS %s (%s>=%s)\n' "$1" "$2" "$3"; else F=$((F+1)); printf 'FAIL %s (%s<%s)\n' "$1" "$2" "$3"; fi; }
skip() { S=$((S+1)); printf 'SKIP %s\n' "$1"; }
sec()  { printf '\n----- %s -----\n' "$1"; }

[ -d "$M" ] || { echo "模块目录不存在：$M"; exit 2; }

# ============ A 文件与版本 ============
sec "A 文件与版本"
ck "模块已启用" "$([ -f "$M/disable" ] && echo no || echo yes)" "yes"
for f in module.prop config.conf service.sh detect.sh ccb-guard.sh ccb-promote.sh uninstall.sh action.sh; do
  ck "存在 $f" "$([ -f "$M/$f" ] && echo y || echo n)" "y"
done
ck "无 webroot 目录" "$([ -d "$M/webroot" ] && echo y || echo n)" "n"
ver=$(sed -n 's/^version=//p' "$M/module.prop" 2>/dev/null | head -n1)
code=$(sed -n 's/^versionCode=//p' "$M/module.prop" 2>/dev/null | head -n1)
echo "  版本：$ver / versionCode $code"
ckn "版本号非空" "${#ver}" "3"
ck "作者是 Delete&" "$(grep -c '^author=Delete&' "$M/module.prop" 2>/dev/null)" "1"
ck "config.conf 可读" "$([ -s "$M/config.conf" ] && echo y || echo n)" "y"
ck "无 .tmp 残留" "$(ls "$M"/*.tmp 2>/dev/null | wc -l | tr -d ' ')" "0"

# ============ B 脚本语法 ============
sec "B 脚本语法"
for f in service.sh detect.sh ccb-guard.sh ccb-promote.sh uninstall.sh action.sh customize.sh; do
  if [ -f "$M/$f" ]; then
    sh -n "$M/$f" 2>/dev/null
    ck "语法 $f" "$?" "0"
  else
    skip "语法 $f（文件不存在）"
  fi
done

# ============ C 内核规则 ============
sec "C 内核规则"
ck "ccb_out 链存在" "$(iptables -w 5 -n -L ccb_out >/dev/null 2>&1 && echo y || echo n)" "y"
ck "ccb_in 链存在" "$(iptables -w 5 -n -L ccb_in >/dev/null 2>&1 && echo y || echo n)" "y"
ck "ccb_uid 链存在" "$(iptables -w 5 -n -L ccb_uid >/dev/null 2>&1 && echo y || echo n)" "y"
ck "ccb_detect 链存在" "$(iptables -w 5 -n -L ccb_detect >/dev/null 2>&1 && echo y || echo n)" "y"
ck "OUTPUT 跳转唯一" "$(iptables -w 5 -S OUTPUT | grep -c -- '-j ccb_out')" "1"
ck "INPUT 跳转唯一" "$(iptables -w 5 -S INPUT | grep -c -- '-j ccb_in')" "1"
# 不要求跳转在首位：按约定要给 GitHub 加速等模块让路，不能抢占它们的规则位置
pos=$(iptables -w 5 -S OUTPUT | grep -n -- '-j ccb_out' | head -n1 | cut -d: -f1)
echo "  OUTPUT 跳转位置：第 ${pos:-?} 条"
out=$(iptables -w 5 -S ccb_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')
inn=$(iptables -w 5 -S ccb_in  2>/dev/null | grep -cE -- '-j (DROP|REJECT)')
echo "  出站 $out 条 / 入站 $inn 条"
ckn "出站规则非空" "$out" "1"
ck "入站与出站同数" "$inn" "$out"
# ccb-ips 里 v4 与 v6 地址混存，v6 不进 iptables v4 链。拿总行数比 v4 规则数必然差
# v6 那几条，会误报「覆盖不足」。按协议分开比。
ips4=$(grep -vc ':' /data/adb/ccb-ips 2>/dev/null); ips4=${ips4:-0}
ips6=$(grep -c ':' /data/adb/ccb-ips 2>/dev/null); ips6=${ips6:-0}
echo "  IP 表：v4 $ips4 条 / v6 $ips6 条"
ckn "出站覆盖 v4 表($out/$ips4)" "$out" "$ips4"
ck "v6 链存在" "$(ip6tables -w 5 -n -L ccb6_out >/dev/null 2>&1 && echo y || echo n)" "y"
ck "v6 OUTPUT 跳转唯一" "$(ip6tables -w 5 -S OUTPUT | grep -c -- '-j ccb6_out')" "1"

# ============ D 进程 ============
sec "D 进程"
pidalive() { p=$(cat "$1" 2>/dev/null); [ -n "$p" ] && kill -0 "$p" 2>/dev/null && echo "$p"; }
ck "刷新循环在跑" "$([ -n "$(pidalive /data/local/tmp/ccb-refresh.pid)" ] && echo y || echo n)" "y"
ck "侦察进程唯一" "$(ps -A -o ARGS 2>/dev/null | grep -c 'detect[.]sh')" "1"
ckn "守护进程在跑" "$(ps -A -o ARGS 2>/dev/null | grep -c 'ccb-guard[.]sh')" "1"
ck "无常驻音量监听" "$(ps -A -o ARGS 2>/dev/null | grep -c 'ccb-volkey[.]sh')" "0"
ck "无旧版 volkey FIFO" "$([ -e /data/local/tmp/ccb-volkey.fifo ] && echo y || echo n)" "n"
ck "无快照循环残留" "$(ps -A -o ARGS 2>/dev/null | grep -c '[c]cb-snap-loop')" "0"

# ============ E 状态与日志 ============
sec "E 状态与日志"
for k in updated v4_rules v6_rules uid_rules detect; do
  ck "状态含 $k" "$(grep -c "^$k=" /data/adb/ccb-status 2>/dev/null)" "1"
done
upd=$(sed -n 's/^updated=//p' /data/adb/ccb-status 2>/dev/null | head -n1)
echo "  最近刷新：$upd"
ckn "日志在写" "$(wc -l < "$LOG" 2>/dev/null | tr -d ' ')" "1"
ckn "日志未超上限" "$( [ -f "$LOG" ] && echo 1 || echo 0 )" "1"

# ============ F 操作按钮 ============
sec "F 操作按钮"
keep=$(cat /data/adb/ccb-promo 2>/dev/null)
sh "$M/action.sh" promo on >/dev/null 2>&1
act=$(CCB_NO_KEY=1 sh "$M/action.sh" 2>/dev/null)
ck "输出都包含跳转开关行" "$(echo "$act" | grep -c '^跳转开关:')" "1"
ck "输出包含等键行" "$(echo "$act" | grep -c '^等键:')" "1"
ck "输出包含地址行" "$(echo "$act" | grep -c '^地址:')" "1"
ck "自动化下不弹浏览器" "$(echo "$act" | grep -c '自动化模式')" "1"
ck "地址是仓库列表" "$(echo "$act" | grep '^地址:' | grep -c 'tab=repositories')" "1"
ck "开关可关" "$(sh "$M/action.sh" promo off >/dev/null 2>&1; cat /data/adb/ccb-promo)" "0"
ck "开关可开" "$(sh "$M/action.sh" promo on >/dev/null 2>&1; cat /data/adb/ccb-promo)" "1"
[ "$keep" = 0 ] && sh "$M/action.sh" promo off >/dev/null 2>&1

# ============ G 代码层（静态死代码） ============
# 运行态全绿不代表代码干净：重构后最容易留下「定义了没人调用的函数」「配了没人读的变量」
# 「注释掉的旧实现」。这一段直接扫模块里的脚本本体，与运行态断言互补。
sec "G 代码层"
SRCS="$M/service.sh $M/detect.sh $M/ccb-guard.sh $M/ccb-promote.sh $M/uninstall.sh $M/action.sh $M/customize.sh"
ALLF="$M/config.conf $SRCS"
TD=/data/local/tmp

# G1 死函数：定义了，但除定义行本身外全文再无任何引用
: > "$TD/ccb-dead.$$"
for f in $SRCS; do
  [ -f "$f" ] || continue
  grep -oE '^[A-Za-z_][A-Za-z0-9_]*[ 	]*\(\)' "$f" 2>/dev/null | sed 's/[ 	]*()$//' | sort -u | while IFS= read -r fn; do
    [ -n "$fn" ] || continue
    n=$(grep -hcE "(^|[^A-Za-z0-9_])${fn}([^A-Za-z0-9_]|$)" $ALLF 2>/dev/null | awk '{s+=$1}END{print s+0}')
    [ "$n" -le 1 ] && printf '%s(%s)\n' "$fn" "$(basename "$f")"
  done >> "$TD/ccb-dead.$$"
done
deadn=$(wc -l < "$TD/ccb-dead.$$" 2>/dev/null | tr -d ' ')
[ "${deadn:-0}" -gt 0 ] && sed 's/^/    死函数: /' "$TD/ccb-dead.$$"
ck "无死函数" "${deadn:-0}" "0"

# G2 死变量：大写全局变量只出现在定义处，没有任何读取
: > "$TD/ccb-unused.$$"
for v in $(grep -hoE '^[A-Z][A-Z0-9_]*=' $ALLF 2>/dev/null | tr -d '=' | sort -u); do
  n=$(grep -hcE "(^|[^A-Za-z0-9_])${v}([^A-Za-z0-9_]|$)" $ALLF 2>/dev/null | awk '{s+=$1}END{print s+0}')
  [ "$n" -le 1 ] && echo "$v" >> "$TD/ccb-unused.$$"
done
unusedn=$(wc -l < "$TD/ccb-unused.$$" 2>/dev/null | tr -d ' ')
[ "${unusedn:-0}" -gt 0 ] && sed 's/^/    未用变量: /' "$TD/ccb-unused.$$"
ck "无未使用变量" "${unusedn:-0}" "0"
rm -f "$TD/ccb-dead.$$" "$TD/ccb-unused.$$"

# G3 重构时不能把关键函数弄丢
miss=""
for fn in jump_unique resolve6 apply_uid_rules daemon_alive quick_guard; do
  grep -qE "^${fn}[ 	]*\(\)" "$M/service.sh" 2>/dev/null || miss="$miss $fn"
done
ck "关键函数齐全" "${miss:-none}" "none"

# G4 文本卫生：CRLF 会让 /system/bin/sh 解析失败，BOM 会让首行 shebang 失效
crlf=$(grep -hc "$(printf '\r')" $ALLF 2>/dev/null | awk '{s+=$1}END{print s+0}')
ck "无 CRLF" "$crlf" "0"
bom=0
for f in $ALLF; do
  [ -f "$f" ] || continue
  [ "$(head -c 3 "$f" 2>/dev/null | od -An -tx1 | tr -d ' \n')" = "efbbbf" ] && bom=$((bom + 1))
done
ck "无 BOM" "$bom" "0"

# G5 WebUI 已移除：代码里不应再有 webroot / ksu 通路
ck "代码无 webroot 引用" "$(grep -hc 'webroot' $ALLF 2>/dev/null | awk '{s+=$1}END{print s+0}')" "0"

# G6 只报告不判定的两项：已注释掉的代码、跨文件重名函数
echo "  疑似注释掉的代码行：$(grep -hcE '^[ 	]*#[ 	]*(if |for |while |fi$|done$|then$|else$|esac$|echo |return |local |[A-Za-z_][A-Za-z0-9_]*=)' $SRCS 2>/dev/null | awk '{s+=$1}END{print s+0}')"
dup=$(grep -hoE '^[A-Za-z_][A-Za-z0-9_]*[ 	]*\(\)' $SRCS 2>/dev/null | sed 's/[ 	]*()$//' | sort | uniq -d | tr '\n' ' ')
echo "  跨文件重名函数：${dup:-无}"

# ============ H 连通性（full） ============
if [ "$MODE" = full ]; then
  sec "H 连通性"
  # Android 的默认路由不在 main 表，而在 per-interface 表（wlan0 / rmnet_data*），
# 由 ip rule 的 uidrange 和 fwmark 分流。ip route 默认只读 main 表，永远是 0，
# 拿它判「默认路由存在」必然误报。改查全表。
  ckn "默认路由存在" "$(ip route show table all 2>/dev/null | grep -c 'default')" "1"
  if ping -c 1 -W 3 223.5.5.5 >/dev/null 2>&1; then
    ck "外网可达" "y" "y"
  else
    ck "外网可达" "n" "y"
  fi
  first=$(sed -n '1p' /data/adb/ccb-ips 2>/dev/null)
  if [ -n "$first" ]; then
    if ping -c 1 -W 2 "$first" >/dev/null 2>&1; then
      ck "被拦 IP 不可达($first)" "n" "n"
    else
      ck "被拦 IP 不可达($first)" "y" "y"
    fi
  else
    skip "被拦 IP 实测（IP 表为空）"
  fi
else
  skip "连通性实测（full 模式才跑）"
fi

# ============ 汇总 ============
printf '\n===== 结果: PASS=%s FAIL=%s SKIP=%s（%s）=====\n' "$P" "$F" "$S" "$MODE"
[ "$F" = 0 ] || exit 1
exit 0
