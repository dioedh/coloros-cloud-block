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

# v1.4.3：音量键跳转对齐 GitHub 加速模块的实现——不常驻监听，点「操作」时才读一次按键
JUMP_URL=${JUMP_URL:-https://github.com/dioedh?tab=repositories}
PROMO_FLAG=/data/adb/ccb-promo
promo_state() {
  v=$(cat "$PROMO_FLAG" 2>/dev/null)
  case "$v" in 0|off|no) printf 0 ;; *) printf 1 ;; esac
}
keys_on() {
  case "${ST_KEYS:-1}" in 0|off|no) return 1 ;; *) return 0 ;; esac
}
# 返回：0=按了音量+ 1=按了音量- 2=开关关 3=自动化跳过（CCB_NO_KEY）4=getevent 不可用/没识别
key_wait() {
  keys_on || return 2
  # 自动化调用（热加载、测试脚本、adb）必须带 CCB_NO_KEY=1，否则会一直等按键
  [ -n "$CCB_NO_KEY" ] && return 3
  # 非交互环境（adb shell / su -c 里跑、stdin 不是终端）按自动化处理，避免看起来像卡死
  # CCB_KEY_FORCE=1 是测试用的强制入口（测试替身 getevent 时 stdin 一定不是终端）
  [ -t 0 ] || [ -n "$CCB_KEY_FORCE" ] || return 3
  command -v getevent >/dev/null 2>&1 || return 4
  # 不按节点过滤：同一台机的音量+ 会在不同 event 节点之间飘，写死节点必然时灵时不灵
  _ev=$(getevent -l 2>/dev/null | grep -m1 -E 'KEY_VOLUME(UP|DOWN).*DOWN')
  case "$_ev" in
    *KEY_VOLUMEUP*)   return 0 ;;
    *KEY_VOLUMEDOWN*) return 1 ;;
  esac
  return 4
}
case "$1" in
  repo|github|home)
    am start -a android.intent.action.VIEW -d "$REPO_URL" >/dev/null 2>&1       || echo "打开失败：可以手动访问 $REPO_URL"
    exit 0 ;;
  promo)
    case "$2" in
      on)  echo 1 > "$PROMO_FLAG" 2>/dev/null || { echo "写入失败：$PROMO_FLAG 不可写（要以 root 运行）"; exit 1; }
           echo "已开启：点「操作」后音量+ 打开 $JUMP_URL" ;;
      off) echo 0 > "$PROMO_FLAG" 2>/dev/null || { echo "写入失败：$PROMO_FLAG 不可写（要以 root 运行）"; exit 1; }
           echo "已关闭：点「操作」只显示状态（sh action.sh promo on 可再开）" ;;
      *)   [ "$(promo_state)" = 1 ] && echo "当前：开" || echo "当前：关（sh action.sh promo on 开启）" ;;
    esac
    exit 0 ;;
  rel|release|releases|keys)
    echo "== 音量键快捷 =="
    echo "  音量+ ：打开 $JUMP_URL"
    echo "  音量- ：只打印链接，不跳转"
    keys_on || { echo "  开关已关闭（ST_KEYS=0，config.conf 改成 1 可开）"; echo "  链接：$JUMP_URL"; exit 0; }
    echo "  等待按键中（ST_KEYS=0 可关闭此入口）"
    key_wait; _r=$?
    case "$_r" in
      0) am start -a android.intent.action.VIEW -d "$JUMP_URL" >/dev/null 2>&1            && echo "已打开：$JUMP_URL"            || echo "打开失败：可以手动访问 $JUMP_URL" ;;
      1) echo "已取消跳转。链接：$JUMP_URL" ;;
      3) echo "已跳过按键等待（自动化模式 CCB_NO_KEY）。链接：$JUMP_URL" ;;
      *) echo "getevent 不可用，按键识别不了。链接：$JUMP_URL" ;;
    esac
    exit 0 ;;
esac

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

echo "=== 音量键跳转（v1.4.3） ==="
[ "$(promo_state)" = 1 ] && echo "跳转开关: 开（sh action.sh promo off 关闭）" || echo "跳转开关: 关（sh action.sh promo on 开启）"
keys_on && echo "等键: 开（ST_KEYS=1：点「操作」后音量+ 跳转、音量- 取消）" || echo "等键: 关（ST_KEYS=0：点「操作」直接开主页）"
echo "地址: $JUMP_URL"
vp=$(cat /data/local/tmp/ccb-volkey.pid 2>/dev/null)
[ -n "$vp" ] && kill -0 "$vp" 2>/dev/null && echo "注意: 检测到旧版常驻监听 pid=$vp（升级安装后应消失）"

echo "=== 最近状态 ==="
cat "$STAT" 2>/dev/null

echo "=== 日志尾部 ==="
tail -n 5 "$LOG" 2>/dev/null

echo "=== 项目主页 ==="
echo "  $REPO_URL"
if [ "$(promo_state)" = 1 ]; then
  if keys_on; then
    echo "  跳转入口：音量键（音量+ 打开 $JUMP_URL / 音量- 不跳；ST_KEYS=0 关闭）"
    key_wait; _r=$?
    case "$_r" in
      0) am start -a android.intent.action.VIEW -d "$JUMP_URL" >/dev/null 2>&1            && echo "  已打开（音量+）：$JUMP_URL"
         exit 0 ;;
      1) echo "  已取消跳转（音量-）。链接：$JUMP_URL"
         exit 0 ;;
      3) echo "  自动化模式（CCB_NO_KEY）：不打开浏览器。链接：$JUMP_URL"
         exit 0 ;;
    esac
  fi
  am start -a android.intent.action.VIEW -d "$REPO_URL" >/dev/null 2>&1
  echo "  已打开主页（ST_KEYS=0 或 getevent 不可用；sh action.sh promo off 关闭跳转）"
else
  echo "  跳转开关：关（sh action.sh promo on 开启，或 sh action.sh repo 直接打开）"
fi
