#!/system/bin/sh
# 模块操作按钮：显示当前状态
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block
[ -f "$MODDIR/config.conf" ] && . "$MODDIR/config.conf"
LOG=/data/adb/ccb.log
STAT=/data/adb/ccb-status
PIDF=/data/local/tmp/ccb-refresh.pid

echo "=== coloros-cloud-block ==="
grep -E '^(version|versionCode)=' "$MODDIR/module.prop" 2>/dev/null

echo "=== 链状态 ==="
iptables -n -L ccb_out >/dev/null 2>&1 && echo "ccb_out: 已建立" || echo "ccb_out: 缺失"
iptables -S OUTPUT 2>/dev/null | grep -q -- '-j ccb_out' && echo "OUTPUT 跳转: 在" || echo "OUTPUT 跳转: 缺失"
iptables -S INPUT 2>/dev/null | grep -q -- '-j ccb_in' && echo "INPUT 跳转: 在" || echo "INPUT 跳转: 缺失"

echo "=== 规则数 ==="
echo "出站 DROP: $(iptables -S ccb_out 2>/dev/null | grep -c 'DROP')"
echo "入站 DROP: $(iptables -S ccb_in 2>/dev/null | grep -c 'DROP')"
if command -v ip6tables >/dev/null 2>&1; then
  echo "v6 出站  : $(ip6tables -S ccb6_out 2>/dev/null | grep -c 'DROP')"
fi

echo "=== 命中计数（前 5） ==="
iptables -nvL ccb_out 2>/dev/null | awk '$1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && ($1+$2) > 0 {print}' | head -5

echo "=== 上传候选（最近 10 条） ==="
CAND=/data/adb/ccb-candidates.tsv
if [ -f "$CAND" ]; then
  echo "候选总数: $(wc -l < "$CAND")"
  awk -F'|' '{print "  "$2" "$3" -> "$4":"$5"/"$6" 上传"$7"B 命中"$8}' "$CAND" | tail -n 10
else
  echo "  无候选（DETECT_ENABLE=0 或尚未采样）"
fi
echo "  确认拦截: su -c 'sh /data/adb/modules/coloros-cloud-block/ccb-promote.sh <IP>'"

echo "=== 新包首次联网（v1.2.2） ==="
NP=/data/adb/ccb-newpkgs.tsv
if [ -f "$NP" ]; then
  echo "观察中: $(wc -l < "$NP") 条"
  awk -F'|' '{printf "  %s(%s) 发现=%s 首次联网=%s %s:%s\n", $2, $1, $3, $4, $5, $6}' "$NP" | tail -n 5
else
  echo "  无记录（NEWPKG_ENABLE=0 或尚未建立包表基线）"
fi

echo "=== 侦察进程 ==="
dp=$(cat /data/local/tmp/ccb-detect.pid 2>/dev/null)
[ -n "$dp" ] && kill -0 "$dp" 2>/dev/null && echo "运行中 pid=$dp" || echo "未运行"

echo "=== 刷新进程 ==="
p=$(cat "$PIDF" 2>/dev/null)
[ -n "$p" ] && kill -0 "$p" 2>/dev/null && echo "运行中 pid=$p" || echo "未运行"

echo "=== 守护进程（v1.2.1） ==="
gp=$(cat /data/local/tmp/ccb-sentinel.pid 2>/dev/null)
[ -n "$gp" ] && kill -0 "$gp" 2>/dev/null && echo "运行中 pid=$gp" || echo "未运行（GUARD_ENABLE=${GUARD_ENABLE:-1}）"

echo "=== 最近状态 ==="
cat "$STAT" 2>/dev/null

echo "=== 日志尾部 ==="
tail -n 5 "$LOG" 2>/dev/null
