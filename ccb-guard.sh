#!/system/bin/sh
# v1.2.12：xtables 锁被别的模块（如 AGH）占住时，单次 -w 5 等不到就重试一次
ipw() { c=$1; shift; "$c" -w 5 "$@" 2>/dev/null; rc=$?; if [ "$rc" = 4 ]; then sleep 1; "$c" -w 5 "$@" 2>/dev/null; rc=$?; fi; return $rc; }

# 守护：刷新循环/侦察进程失活或链跳转丢失时，调用 service.sh 重建（不重启手机）
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block
LOG=/data/adb/coloros-cloud-block/log
GPID=/data/local/tmp/ccb-sentinel.pid
PIDF=/data/local/tmp/ccb-refresh.pid
DPID=/data/local/tmp/ccb-detect.pid
GCFG=/data/adb/coloros-cloud-block/guard.cfg
IPF=/data/adb/coloros-cloud-block/ips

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
  cat "/proc/$p/cmdline" 2>/dev/null | tr '\0' ' ' | grep -q "$2" || return 1
  return 0
}

chain_ok() {
  ipw iptables -n -L ccb_out >/dev/null 2>&1 || return 1
  ipw iptables -S OUTPUT 2>/dev/null | grep -q -- '-j ccb_out' || return 1
  ipw iptables -S INPUT 2>/dev/null | grep -q -- '-j ccb_in' || return 1
  return 0
}

# 单实例闸：热加载时 service.sh 与 detect.sh 可能同时补位，这里按 pid 大小定唯一存活者
# （pid 小的视为更早实例，后启动的直接退出；更晚的实例被先启动的收掉），保证只剩一个守护。
for d in /proc/[0-9]*; do
  p=${d#/proc/}
  [ "$p" = "$$" ] && continue
  case "$(cat "$d/cmdline" 2>/dev/null | tr '\0' ' ')" in
    *"$MODDIR/ccb-guard.sh"*)
      if [ "$p" -lt "$$" ] 2>/dev/null; then
        exit 0
      fi
      kill -9 "$p" 2>/dev/null
      ;;
  esac
done

echo $$ > "$GPID"
log "守护启动 pid=$$"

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
  # 规则数核对：ccb-ips 里同时存着 v4 和 v6 地址，v6 只进 ip6tables。
# 旧版拿总行数比 v4 规则数、再用 20% 容差兜住差口，实际是把「v6 地址占了多少」当成噪声——
# v6 少时看不出，v6 多时会误判规则不足并反复重建。这里改成只数 v4 地址，严格比对。
  n4=$(ipw iptables -S ccb_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')
  want4=$(grep -vc ':' "$IPF" 2>/dev/null)
  case "$want4" in ''|*[!0-9]*) want4=0 ;; esac
  case "$n4" in ''|*[!0-9]*) n4=0 ;; esac
  if [ "$want4" -gt 0 ] && [ "$n4" -lt "$want4" ]; then
    need="${need}出站规则不足($n4/$want4);"
  fi
  # v1.5.1：跳转不再抢首位（给 AdGuard/加速类模块让路），这里改为只校验 OUTPUT 里存在且唯一，
  # 位次由 jump_unique 每轮收敛，不再要求排第一
  jn=$(ipw iptables -S OUTPUT 2>/dev/null | grep -cxF -- "-A OUTPUT -j ccb_out")
  case "$jn" in ''|*[!0-9]*) jn=0 ;; esac
  [ "$jn" -ge 1 ] || need="${need}OUTPUT 跳转缺失;"
  # 注：不校验 ccb_out 与 ADGUARD_OUT 的相对位次。
  # AdGuard 自己会周期性把 ADGUARD_OUT 重新 -A 到链尾，任何"ccb 紧跟其后"的插入都会被下一次重排推翻。
  # 追赶位次会造成无意义的周期性重建（每 5 分钟增删一次 iptables），因此只保证存在且唯一。
  # ccb_out 只对特定云控 IP 做 REJECT，不做全量 ACCEPT/DROP，不会截断其他模块流量。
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
        log "重建完成 出站=$(ipw iptables -S ccb_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)') 刷新=$(cat "$PIDF" 2>/dev/null) 侦察=$(cat "$DPID" 2>/dev/null)"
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

  iv=${GUARD_INTERVAL:-60}
  case "$iv" in ''|*[!0-9]*) iv=60 ;; esac
  [ "$iv" -lt 30 ] 2>/dev/null && iv=30
  sleep "$iv"
done
