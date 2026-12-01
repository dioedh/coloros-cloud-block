#!/system/bin/sh
# v1.2.12：xtables 锁被别的模块（如 AGH）占住时，单次 -w 5 等不到就重试一次
ipw() { c=$1; shift; "$c" -w 5 "$@" 2>/dev/null; rc=$?; if [ "$rc" = 4 ]; then sleep 1; "$c" -w 5 "$@" 2>/dev/null; rc=$?; fi; return $rc; }

# 守护：刷新循环/侦察进程失活或链跳转丢失时，调用 service.sh 重建（不重启手机）
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block
LOG=/data/adb/ccb.log
GPID=/data/local/tmp/ccb-sentinel.pid
PIDF=/data/local/tmp/ccb-refresh.pid
DPID=/data/local/tmp/ccb-detect.pid
GCFG=/data/adb/ccb.guard.cfg
IPF=/data/adb/ccb-ips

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
  # v1.2.12：别的模块（AGH/Clash 等）频繁抢 xtables 锁时，规则可能只灌进去一部分，
  # 这里按 ccb-ips 的条数核对出站 DROP 数量，少了下轮直接重建
  n4=$(ipw iptables -S ccb_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')
  want=$(grep -c . "$IPF" 2>/dev/null)
  case "$want" in ''|*[!0-9]*) want=0 ;; esac
  case "$n4" in ''|*[!0-9]*) n4=0 ;; esac
  # 容差说明：ccb-ips 是域名解析结果的原始清单，同一 IP 既在静态表又在本轮解析结果里时，
  # 装进 iptables 后会被去重，实际规则数恒比清单行数少一两条（实测 31 vs 32）。
  # 用严格相等去核对等于每轮都判"不足"并无条件重建，所以留 20% 容差，
  # 只有规则真的掉了两成以上才认为出问题。
  if [ "$want" -gt 0 ] && [ "$n4" -lt $(( want - want / 5 )) ]; then
    need="${need}出站规则不足($n4/$want,阈值$(( want - want / 5 )));"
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

  iv=${GUARD_INTERVAL:-300}
  case "$iv" in ''|*[!0-9]*) iv=300 ;; esac
  [ "$iv" -lt 30 ] 2>/dev/null && iv=30
  sleep "$iv"
done
