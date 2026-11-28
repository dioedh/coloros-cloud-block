#!/system/bin/sh
# 守护：刷新循环/侦察进程失活或链跳转丢失时，调用 service.sh 重建（不重启手机）
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block
LOG=/data/adb/ccb.log
GPID=/data/local/tmp/ccb-sentinel.pid
PIDF=/data/local/tmp/ccb-refresh.pid
DPID=/data/local/tmp/ccb-detect.pid
GCFG=/data/adb/ccb.guard.cfg

log() { echo "$(date '+%F %T') [guard] $*" >> "$LOG"; }

load_cfg() {
  [ -f "$MODDIR/config.conf" ] || return 0
  tr -d '\r' < "$MODDIR/config.conf" > "$GCFG" 2>/dev/null
  if [ -s "$GCFG" ]; then . "$GCFG"; else . "$MODDIR/config.conf"; fi
}

# $1=pid 文件，$2=cmdline 里的关键字；必须同时命中，避免 pid 复用误判
alive() {
  p=$(cat "$1" 2>/dev/null)
  [ -n "$p" ] || return 1
  kill -0 "$p" 2>/dev/null || return 1
  tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q "$2" || return 1
  return 0
}

chain_ok() {
  iptables -n -L ccb_out >/dev/null 2>&1 || return 1
  iptables -S OUTPUT 2>/dev/null | grep -q -- '-j ccb_out' || return 1
  iptables -S INPUT 2>/dev/null | grep -q -- '-j ccb_in' || return 1
  return 0
}

echo $$ > "$GPID"
log "守护启动 pid=$$
"
fails=0
while :; do
  load_cfg
  if [ "${GUARD_ENABLE:-1}" != 1 ]; then
    log "守护已关闭，退出"
    rm -f "$GPID"
    exit 0
  fi
  if [ ! -f "$MODDIR/module.prop" ]; then
    log "模块目录已不存在，守护退出"
    rm -f "$GPID"
    exit 0
  fi
  need=""
  chain_ok || need="${need}链或跳转缺失;"
  if [ "${DYNAMIC_ENABLE:-1}" = 1 ] && ! alive "$PIDF" 'service\.sh'; then
    need="${need}刷新循环停止;"
  fi
  if [ "${DETECT_ENABLE:-1}" = 1 ] && ! alive "$DPID" 'detect\.sh'; then
    need="${need}侦察进程停止;"
  fi

  if [ -n "$need" ]; then
    fails=$((fails+1))
    th=${GUARD_FAILS:-2}
    case "$th" in ''|*[!0-9]*) th=2 ;; esac
    if [ "$fails" -ge "$th" ]; then
      log "重建：$need（连续 $fails 次）"
      sh "$MODDIR/service.sh" >/dev/null 2>&1
      sleep 2
      if chain_ok; then
        log "重建完成 出站=$(iptables -S ccb_out 2>/dev/null | grep -c DROP) 刷新=$(cat "$PIDF" 2>/dev/null) 侦察=$(cat "$DPID" 2>/dev/null)"
      else
        log "重建后链仍缺失，等下一轮"
      fi
      fails=0
    else
      log "异常第 $fails 次（$need），连续 $th 次才重建"
    fi
  else
    [ "$fails" -gt 0 ] && log "恢复正常，异常计数清零"
    fails=0
  fi

  iv=${GUARD_INTERVAL:-300}
  case "$iv" in ''|*[!0-9]*) iv=300 ;; esac
  [ "$iv" -lt 30 ] 2>/dev/null && iv=30
  sleep "$iv"
done
