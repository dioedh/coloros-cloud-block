#!/system/bin/sh
# v1.2.12：xtables 锁被别的模块（如 AGH）占住时，单次 -w 5 等不到就重试一次
ipw() { c=$1; shift; "$c" -w 5 "$@" 2>/dev/null; rc=$?; if [ "$rc" = 4 ]; then sleep 1; "$c" -w 5 "$@" 2>/dev/null; rc=$?; fi; return $rc; }

# 模块操作按钮：显示当前状态
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block
[ -f "$MODDIR/config.conf" ] && . "$MODDIR/config.conf"
LOG=/data/adb/ccb.log
STAT=/data/adb/ccb-status
PIDF=/data/local/tmp/ccb-refresh.pid

# v1.2.11：REPO_OPEN=1 时点「操作」直接打开仓库页（宣传入口）
REPO_URL=${REPO_URL:-https://github.com/dioedh/coloros-cloud-block}
if [ "${REPO_OPEN:-0}" = 1 ]; then
  am start -a android.intent.action.VIEW -d "$REPO_URL" >/dev/null 2>&1
  echo "已打开仓库页：$REPO_URL"
  exit 0
fi

n=$(grep -E '^name=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2)
echo "=== ${n:-coloros-cloud-block} ==="
grep -E '^(version|versionCode)=' "$MODDIR/module.prop" 2>/dev/null

echo "=== 链状态 ==="
ipw iptables -n -L ccb_out >/dev/null 2>&1 && echo "ccb_out: 已建立" || echo "ccb_out: 缺失"
ipw iptables -S OUTPUT 2>/dev/null | grep -q -- '-j ccb_out' && echo "OUTPUT 跳转: 在" || echo "OUTPUT 跳转: 缺失"
ipw iptables -S INPUT 2>/dev/null | grep -q -- '-j ccb_in' && echo "INPUT 跳转: 在" || echo "INPUT 跳转: 缺失"

echo "=== 规则数 ==="
echo "出站拦截: $(ipw iptables -S ccb_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')"
echo "入站拦截: $(ipw iptables -S ccb_in 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')"
if command -v ip6tables >/dev/null 2>&1; then
  echo "v6 出站  : $(ipw ip6tables -S ccb6_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')"
  echo "v6 uid   : $(ipw ip6tables -S ccb6_uid 2>/dev/null | grep -c 'uid-owner')"
fi

echo "=== 命中计数（前 5） ==="
ipw iptables -nvL ccb_out 2>/dev/null | awk '$1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && ($1+$2) > 0 {print}' | head -5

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

vp=$(cat /data/local/tmp/ccb-volkey.pid 2>/dev/null)
echo "=== 音量+入口（v1.3.3） ==="
if [ "${VOLKEY_REPO_ENABLE:-1}" = 1 ]; then
  echo "开关: 开（VOLKEY_REPO_ENABLE=1）"
  [ -n "$vp" ] && kill -0 "$vp" 2>/dev/null && echo "监听: 运行中 pid=$vp" || echo "监听: 未运行"
  echo "用法: 面具在前台时连按两次音量+ → 打开作者仓库列表"
  echo "关闭: config.conf 第 11 节 VOLKEY_REPO_ENABLE 写 0，再跑一次 service.sh"
else
  echo "开关: 关（VOLKEY_REPO_ENABLE=0）"
  echo "监听: 已关闭（音量键回到系统默认）"
  echo "开启: config.conf 第 11 节 VOLKEY_REPO_ENABLE 写 1，再跑一次 service.sh"
fi
echo "地址: $(grep -E '^VOLKEY_REPO_URL=' "$MODDIR/config.conf" 2>/dev/null | tail -1 | sed 's/^[^=]*=//')"

echo "=== 最近状态 ==="
cat "$STAT" 2>/dev/null

echo "=== 日志尾部 ==="
tail -n 5 "$LOG" 2>/dev/null

echo "=== 仓库 ==="
if [ "${REPO_OPEN:-0}" = 1 ]; then
  echo "$REPO_URL（开关已开：点「操作」直接跳转仓库页）"
else
  echo "$REPO_URL（开关 REPO_OPEN=0：这里只显示地址；设 1 后点「操作」直接跳转）"
fi
