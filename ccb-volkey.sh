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

# 手势（v1.3.1 修复）：2 秒内连按两次音量+ 才跳。单按只当普通调音量，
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

# --reap：兜底收尸。父脚本被 -9 或被别处 kill_strays 强杀时，读设备的 getevent 子进程
# 会留下来继续读 /dev/input（v1.3.3 实测：kill 掉监听后仍剩 1 个，拿着已删除的 FIFO 不退出）
if [ "$1" = "--reap" ]; then
  n=0
  for d in /proc/[0-9]*; do
    p=${d#/proc/}
    case "$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null)" in getevent*) ;; *) continue ;; esac
    case "$(readlink "$d/fd/1" 2>/dev/null)" in */ccb-volkey.fifo*) kill -9 "$p" 2>/dev/null; n=$((n+1)) ;; esac
  done
  [ "$n" -gt 0 ] && log "[volkey] 清理残留 getevent $n 个"
  exit 0
fi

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
# 真正读设备的是 timeout 的子进程 getevent；kill -9 timeout 不会带走它，
# 留一个继续读 /dev/input 的孤儿（v1.3.3 修：实测关闭监听后仍剩 1 个，要等下次按键写管道才因 EPIPE 退出）
gev_child() {
  for d in /proc/[0-9]*; do
    [ "$(awk '{print $4}' "$d/stat" 2>/dev/null)" = "$1" ] && { echo "${d#/proc/}"; return 0; }
  done
}
kill_gev() {
  [ -z "$GEV" ] && return 0
  c=$(gev_child "$GEV")
  [ -n "$c" ] && kill -9 "$c" 2>/dev/null
  kill -9 "$GEV" 2>/dev/null
  GEV=""
}
# 用 FIFO 而不是 `getevent | while` 管道：管道会多出一个同名 shell 子进程，
# 表现为"监听两个"，而且父进程被杀后子进程变孤儿还在读事件（等于关不掉）
# trap 要能立刻生效，所以读循环用 `read -t`（见下），这里 TERM 直接退出
trap 'kill_gev; rm -f "$FIFO"; exit 0' INT TERM
trap 'kill_gev; rm -f "$FIFO"' EXIT
while :; do
  [ -d "$MODDIR" ] || break
  # pid 文件不是自己就必须退：外部停止流程先撤 pid 文件，这样不依赖 trap 能不能跑
  [ "$(cat "$VPID" 2>/dev/null)" = "$$" ] || break
  enabled || { sleep 5; continue; }
  [ -z "$DEV" ] && DEV=$(pick_dev)
  rm -f "$FIFO"
  mkfifo "$FIFO" 2>/dev/null || { DEV=""; sleep 1; continue; }
  kill_gev
  # 带 timeout：万一父进程被强杀，读端 30 秒内也会自己退出，不留常驻孤儿
  timeout 30 getevent -l $DEV 2>/dev/null > "$FIFO" &
  GEV=$!
  while :; do
    # 不能用整块阻塞的 `while read ... done < FIFO`：mksh 在 read 阻塞期间不执行 trap，
    # 实测 TERM 发过去两次脚本还活着，service.sh 只能 -9，而 -9 之后 getevent 就成孤儿。
    # 改成每秒醒一次的 read -t，trap 才有机会跑。
    IFS= read -t 1 -r l
    case "$l" in
      '') [ "$(cat "$VPID" 2>/dev/null)" = "$$" ] || break
          kill -0 "$GEV" 2>/dev/null || break ;;
      *KEY_VOLUMEUP*DOWN*) on_up ;;
    esac
    l=""
  done < "$FIFO"
  kill_gev
  rm -f "$FIFO"
  DEV=""
  sleep 1
done
rm -f "$VPID"
