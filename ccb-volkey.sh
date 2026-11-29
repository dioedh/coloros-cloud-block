#!/system/bin/sh
# v1.3.2：面具 App 在前台时连按两次音量+（2 秒内），用浏览器打开作者仓库列表；config 里 VOLKEY_REPO_ENABLE=0 可关
MODDIR=${0%/*}
VPID=/data/local/tmp/ccb-volkey.pid
LOG=/data/adb/ccb.log
log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

cfgv() { grep -E "^$1=" "$MODDIR/config.conf" 2>/dev/null | tail -1 | sed 's/^[^=]*=//'; }
enabled() { case "$(cfgv VOLKEY_REPO_ENABLE)" in 0) return 1 ;; esac; return 0; }
repo_url() { u=$(cfgv VOLKEY_REPO_URL); [ -z "$u" ] && u="https://github.com/dioedh?tab=repositories"; echo "$u"; }
# 只用窗口焦点判断，不读别的状态；不是面具前台就不动作
magisk_fg() { [ "${CCB_VOLKEY_FORCE:-0}" = 1 ] && return 0; dumpsys window 2>/dev/null | grep -m1 'mCurrentFocus' | grep -q 'magisk'; }
jump() { u=$(repo_url); am start -a android.intent.action.VIEW -d "$u" >/dev/null 2>&1; log "[volkey] 音量+ 打开 $u"; }

# 手势：2 秒内连按两次音量+ 才跳。单按只当普通调音量，
# 避免在面具里调音量（连按上调）时动不动就弹浏览器。
lastp=0
lastjump=0
on_up() {
  now=$(date +%s)
  if [ "$lastp" != 0 ] && [ $((now - lastp)) -le 2 ] && [ "$lastjump" != "$now" ]; then
    lastjump=$now
    magisk_fg && jump
  fi
  lastp=$now
}

# 自检钩子：1=直接跳一次；2=模拟连按两次（应跳一次）；3=模拟只按一次（应不跳）
case "${CCB_VOLKEY_TRIGGER:-0}" in
  1) jump; exit 0 ;;
  2) CCB_VOLKEY_FORCE=1; on_up; on_up; exit 0 ;;
  3) CCB_VOLKEY_FORCE=1; on_up; exit 0 ;;
esac

# pid 文件先写好（service.sh 起完 1 秒就会读它打日志，扫 /proc 要几秒，写晚了日志里会是空 pid）
echo $$ > "$VPID"
# pid 文件可能被后起的实例覆盖，光看它会漏孤儿：按 cmdline 兜底清一遍（只清 sh <本脚本> 这种直接起的）
for d in /proc/[0-9]*; do
  p=${d#/proc/}
  [ "$p" = "$$" ] && continue
  cl=$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null)
  case "$cl" in
    "sh $MODDIR/ccb-volkey.sh"*) kill -9 "$p" 2>/dev/null ;;
  esac
done
log "[volkey] 监听启动 pid=$$"

# 挑一个真能阻塞读的设备：把多个设备一起交给 getevent 时，只要其中一个打不开，
# getevent 会立刻退出，外层循环就变成每秒几百次的空转（狂占 CPU，还会被杂散按键事件抓乱）
pick_dev() {
  for d in $(getevent -pl 2>/dev/null | awk '/^add device/{dev=$NF} /KEY_VOLUMEUP/{print dev}' | sort -u); do
    timeout 1 getevent -l "$d" >/dev/null 2>&1
    [ $? = 124 ] && { echo "$d"; return 0; }
  done
  return 1
}

DEV=""
FIFO=/data/local/tmp/ccb-volkey.fifo
GEV=""
# 用 FIFO 而不是 `getevent | while` 管道：管道会多出一个同名 shell 子进程，
# 表现为"监听两个"，而且父进程被杀后子进程变孤儿还在读事件（等于关不掉）
trap 'kill -9 "$GEV" 2>/dev/null; rm -f "$FIFO"' INT TERM EXIT
while :; do
  [ -d "$MODDIR" ] || break
  enabled || { sleep 5; continue; }
  [ -z "$DEV" ] && DEV=$(pick_dev)
  rm -f "$FIFO"
  mkfifo "$FIFO" 2>/dev/null || { DEV=""; sleep 1; continue; }
  # 带 timeout：万一父进程被强杀，读端 30 秒内也会自己退出，不留常驻孤儿
  timeout 30 getevent -l $DEV 2>/dev/null > "$FIFO" &
  GEV=$!
  while IFS= read -r l; do
    case "$l" in *KEY_VOLUMEUP*DOWN*) on_up ;; esac
  done < "$FIFO"
  kill -9 "$GEV" 2>/dev/null
  rm -f "$FIFO"
  DEV=""
  sleep 1
done
rm -f "$VPID"
