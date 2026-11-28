#!/system/bin/sh
# coloros-cloud-block 启动脚本：建链、灌规则、起自动刷新、侦察与守护（v1.2.2）

MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block
CFG="$MODDIR/config.conf"
CLEAN=/data/adb/ccb.conf.lf
LOG=/data/adb/ccb.log
IPF=/data/adb/ccb-ips
DYN=/data/adb/ccb-dyn
DYN_N=/data/adb/ccb-dyn.new
DYN_CUR=/data/adb/ccb-dyn.cur
EXTRA=/data/adb/ccb-extra
CAND=/data/adb/ccb-candidates.tsv
DPID=/data/local/tmp/ccb-detect.pid
GPID=/data/local/tmp/ccb-sentinel.pid
STAT=/data/adb/ccb-status
PIDF=/data/local/tmp/ccb-refresh.pid
BBNS=/data/adb/magisk/busybox

CO=ccb_out
CI=ccb_in
C6O=ccb6_out
C6I=ccb6_in

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

# 日志轮转：先按 300 行，再按 50 行，最后按字节硬截断 LOG_MAX
rot() {
  [ -f "$LOG" ] || return 0
  max=${LOG_MAX:-131072}
  sz=$(wc -c < "$LOG" 2>/dev/null)
  [ -z "$sz" ] && return 0
  [ "$sz" -le "$max" ] 2>/dev/null && return 0
  tail -n 300 "$LOG" > "$LOG.t" 2>/dev/null && mv "$LOG.t" "$LOG"
  sz=$(wc -c < "$LOG" 2>/dev/null); sz=${sz:-0}
  if [ "$sz" -gt "$max" ] 2>/dev/null; then
    tail -n 50 "$LOG" > "$LOG.t" 2>/dev/null && mv "$LOG.t" "$LOG"
    sz=$(wc -c < "$LOG" 2>/dev/null); sz=${sz:-0}
  fi
  if [ "$sz" -gt "$max" ] 2>/dev/null; then
    tail -c "$max" "$LOG" > "$LOG.t" 2>/dev/null && mv "$LOG.t" "$LOG"
  fi
}

# 读配置：先剥掉 CRLF 行尾再 source（Windows 记事本保存的文件曾导致规则全丢）
load_cfg() {
  [ -f "$CFG" ] || return 0
  tr -d '\r' < "$CFG" > "$CLEAN" 2>/dev/null
  if [ -s "$CLEAN" ]; then
    cmp -s "$CLEAN" "$CFG" 2>/dev/null || log "配置含 CRLF，已自动按 LF 读取"
    . "$CLEAN"
  else
    . "$CFG"
  fi
}

load_cfg

# 解析域名：优先用 Magisk busybox 的 nslookup 取全部 A/AAAA 记录
# （一个域名常有 4~5 条 A 记录，只用 ping 只会拿到一条，其余记录照样能连通）
resolve() {
  h=$1
  if [ -x "$BBNS" ]; then
    r=$("$BBNS" nslookup "$h" 127.0.0.1 2>/dev/null | awk '/^Name:/{f=1} f && /^Address [0-9]+:/{print $NF}')
    [ -z "$r" ] && r=$("$BBNS" nslookup "$h" 2>/dev/null | awk '/^Name:/{f=1} f && /^Address [0-9]+:/{print $NF}')
    [ -n "$r" ] && { echo "$r"; return 0; }
  fi
  ping -c 1 -W 2 "$h" 2>/dev/null | awk 'NR==1{gsub(/[()]/,"",$3); if ($3 ~ /^[0-9a-fA-F:.]+$/) print $3}'
}

is_v4() { echo "$1" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/?[0-9]*$'; }
is_v6() { case "$1" in *:*) return 0 ;; *) return 1 ;; esac; }
have6() { command -v ip6tables >/dev/null 2>&1; }

# 回环、私有、保留、链路本地地址一律不进规则（域名被 DNS 屏蔽后常解析成 127.0.0.1）
skip_ip() {
  case "$1" in
    127.*|0.0.0.0|'') return 0 ;;
    ::|::1) return 0 ;;
    fe8*|fe9*|fea*|feb*|fc??:*|fd??:*|ff??:*) return 0 ;;
  esac
  echo "$1" | grep -Eq '^10\.|^192\.168\.|^169\.254\.|^172\.(1[6-9]|2[0-9]|3[01])\.|^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.' && return 0
  return 1
}

ensure_chains() {
  iptables -n -L $CO >/dev/null 2>&1 || iptables -N $CO
  iptables -n -L $CI >/dev/null 2>&1 || iptables -N $CI
  iptables -C OUTPUT -j $CO 2>/dev/null || iptables -I OUTPUT 1 -j $CO
  iptables -C INPUT  -j $CI 2>/dev/null || iptables -I INPUT  1 -j $CI
  if [ "$IPV6_ENABLE" = 1 ] && have6; then
    ip6tables -n -L $C6O >/dev/null 2>&1 || ip6tables -N $C6O
    ip6tables -n -L $C6I >/dev/null 2>&1 || ip6tables -N $C6I
    ip6tables -C OUTPUT -j $C6O 2>/dev/null || ip6tables -I OUTPUT 1 -j $C6O
    ip6tables -C INPUT  -j $C6I 2>/dev/null || ip6tables -I INPUT  1 -j $C6I
  fi
}

# 汇总候选 IP（静态 + 本轮动态解析 + 上一轮动态缓存）并排序去重
collect_ips() {
  : > "$IPF"
  for ip in $STATIC_IPS; do
    [ -z "$ip" ] && continue
    skip_ip "$ip" && continue
    echo "$ip" >> "$IPF"
  done
  # 用户从候选表确认后写入的追加名单
  if [ -f "$EXTRA" ]; then
    while read -r ip; do
      [ -z "$ip" ] && continue
      skip_ip "$ip" && continue
      echo "$ip" >> "$IPF"
    done < "$EXTRA"
  fi
  : > "$DYN_CUR"
  if [ "$DYNAMIC_ENABLE" = 1 ]; then
    for h in $DYNAMIC_DOMAINS; do
      for ip in $(resolve "$h"); do
        skip_ip "$ip" || echo "$ip" >> "$DYN_CUR"
      done
    done
  fi
  sort -u "$DYN_CUR" > "$DYN_CUR.u" 2>/dev/null && mv "$DYN_CUR.u" "$DYN_CUR"
  sticky=0
  dyn_total=$(wc -l < "$DYN_CUR" 2>/dev/null); dyn_total=${dyn_total:-0}
  if [ "$DYNAMIC_ENABLE" = 1 ]; then
    sh_=${DYNAMIC_STICKY_HOURS:-24}
    case "$sh_" in ''|*[!0-9]*) sh_=24 ;; esac
    if [ "$sh_" -gt 0 ] 2>/dev/null; then
      now=$(date +%s); ttl=$((sh_ * 3600))
      : > "$DYN_N"
      if [ -f "$DYN" ]; then
        while read -r cip cts; do
          [ -z "$cip" ] && continue
          if cut -d' ' -f1 "$DYN_CUR" | grep -qxF "$cip"; then
            echo "$cip $now" >> "$DYN_N"
          else
            age=$((now - ${cts:-0}))
            if [ "$age" -lt "$ttl" ] 2>/dev/null; then
              echo "$cip $cts" >> "$DYN_N"
              echo "$cip" >> "$DYN_CUR"
              sticky=$((sticky+1))
            fi
          fi
        done < "$DYN"
      fi
      while read -r ip; do
        [ -z "$ip" ] && continue
        cut -d' ' -f1 "$DYN_N" | grep -qxF "$ip" || echo "$ip $now" >> "$DYN_N"
      done < "$DYN_CUR"
      sort -u "$DYN_CUR" > "$DYN_CUR.u" 2>/dev/null && mv "$DYN_CUR.u" "$DYN_CUR"
      mv "$DYN_N" "$DYN" 2>/dev/null
      dyn_total=$(wc -l < "$DYN_CUR" 2>/dev/null); dyn_total=${dyn_total:-0}
      [ "$sticky" -gt 0 ] && log "动态缓存保留 $sticky 条（${sh_}h 内有效）"
    else
      rm -f "$DYN" "$DYN_N"
    fi
    cat "$DYN_CUR" >> "$IPF"
  else
    rm -f "$DYN" "$DYN_N"
  fi
  sort -u "$IPF" > "$IPF.u" 2>/dev/null && mv "$IPF.u" "$IPF"
}

apply_rules() {
  load_cfg                     # 每次刷新都重读配置，改 config 后不用重启循环
  ensure_chains
  collect_ips

  # 记录上一轮命中再清零，日志里留下历史，便于判断静态 IP 是否过期
  hi=$(iptables -nvL $CO 2>/dev/null | awk '$1 > 0 && $3 == "DROP" {printf "%s:%s ", $NF, $1}')
  [ -n "$hi" ] && log "上轮命中: $hi"

  iptables -F $CO 2>/dev/null
  iptables -F $CI 2>/dev/null

  if [ "$IPV6_ENABLE" = 1 ] && have6; then
    ip6tables -F $C6O 2>/dev/null
    ip6tables -F $C6I 2>/dev/null
  elif have6; then
    # 从开改关：摘跳转、删链，避免配置写 0 但 v6 还在拦
    ip6tables -D OUTPUT -j $C6O 2>/dev/null
    ip6tables -D INPUT  -j $C6I 2>/dev/null
    ip6tables -F $C6O 2>/dev/null; ip6tables -X $C6O 2>/dev/null
    ip6tables -F $C6I 2>/dev/null; ip6tables -X $C6I 2>/dev/null
  fi

  v4=0; v6=0
  while IFS= read -r ip; do
    [ -z "$ip" ] && continue
    if is_v4 "$ip"; then
      iptables -A $CO -d "$ip" -j DROP 2>/dev/null && v4=$((v4+1))
      iptables -A $CI -s "$ip" -j DROP 2>/dev/null
    elif is_v6 "$ip" && [ "$IPV6_ENABLE" = 1 ] && have6; then
      ip6tables -A $C6O -d "$ip" -j DROP 2>/dev/null && v6=$((v6+1))
      ip6tables -A $C6I -s "$ip" -j DROP 2>/dev/null
    fi
  done < "$IPF"

  u=0
  # 注意：BLOCK_UIDS 常写成多行字符串，空值时仍含换行，必须先去空白再判断
  if [ -n "$(echo $BLOCK_UIDS)" ] || [ "$PKG_BLOCK_ENABLE" = 1 ]; then
    iptables -n -L ccb_uid >/dev/null 2>&1 || iptables -N ccb_uid 2>/dev/null
    iptables -C $CO -j ccb_uid 2>/dev/null || iptables -I $CO 1 -j ccb_uid
    iptables -F ccb_uid 2>/dev/null
    for id in $BLOCK_UIDS; do
      case "$id" in ''|*[!0-9]*) continue ;; esac
      iptables -A ccb_uid -m owner --uid-owner "$id" -j DROP && u=$((u+1))
    done
    if [ "$PKG_BLOCK_ENABLE" = 1 ]; then
      for p in $PKG_LIST; do
        puid=$(pm list packages -U "$p" 2>/dev/null | awk '{print $2}' | cut -d ':' -f 2 | head -1)
        [ -z "$puid" ] && continue
        iptables -A ccb_uid -m owner --uid-owner "$puid" -j DROP && u=$((u+1))
      done
    fi
  else
    # 从开改成关：摘跳转、清空并删掉空链，避免残留继续断网
    iptables -D $CO -j ccb_uid 2>/dev/null
    iptables -F ccb_uid 2>/dev/null; iptables -X ccb_uid 2>/dev/null
  fi

  # 侦察链：只计数不丢包，挂在 ccb_out 末尾（RETURN 回原链继续）
  if [ "$DETECT_ENABLE" = 1 ]; then
    iptables -n -L ccb_detect >/dev/null 2>&1 || iptables -N ccb_detect 2>/dev/null
    iptables -C $CO -j ccb_detect 2>/dev/null || iptables -A $CO -j ccb_detect
  else
    iptables -D $CO -j ccb_detect 2>/dev/null
    iptables -F ccb_detect 2>/dev/null; iptables -X ccb_detect 2>/dev/null
  fi

  {
    echo "updated=$(date '+%F %T')"
    echo "v4_rules=$v4"
    echo "v6_rules=$v6"
    echo "pkg_block=$PKG_BLOCK_ENABLE"
    echo "uid_rules=$u"
    echo "dyn_total=${dyn_total:-0}"
    echo "dyn_sticky=$sticky"
    echo "detect=${DETECT_ENABLE:-0}"
  } > "$STAT"

  log "规则已刷新：v4=$v4 v6=$v6 整包=$PKG_BLOCK_ENABLE(u=$u) 动态=${dyn_total:-0}(缓存$sticky)"
}

refresh_loop() {
  while :; do
    sleep "${REFRESH_INTERVAL:-3600}"
    CCB_NO_LOOP=1 sh "$MODDIR/service.sh" >/dev/null 2>&1
    rot
  done
}

loop_pid() { cat "$PIDF" 2>/dev/null; }

# pid 文件里的进程必须真的是本模块的循环，避免 pid 复用时误判
loop_alive() {
  p=$(loop_pid)
  [ -n "$p" ] || return 1
  kill -0 "$p" 2>/dev/null || return 1
  tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'service\.sh' || return 1
  return 0
}

# 清掉不是当前 pid 的其他刷新循环（历史上出现过两条循环并存）
kill_dupes() {
  keep=$(loop_pid)
  iv=${REFRESH_INTERVAL:-3600}
  ps -A -o PID,PPID,ARGS 2>/dev/null | awk -v iv="$iv" '$3 == "sleep" && $4 == iv {print $2}' | sort -u > "$PIDF.dupes"
  while read -r p; do
    [ -z "$p" ] && continue
    [ "$p" = "$keep" ] && continue
    kill -0 "$p" 2>/dev/null || continue
    # 先 STOP 冻结循环 shell（否则杀了 sleep 它会立即再起一个），再杀子进程，最后 -9 本体
    kill -STOP "$p" 2>/dev/null
    ps -A -o PID,PPID 2>/dev/null | awk -v pp="$p" '$2 == pp {print $1}' | while read -r c; do
      kill -9 "$c" 2>/dev/null
    done
    kill -9 "$p" 2>/dev/null
    sleep 1
    log "清理重复刷新循环 pid=$p"
  done < "$PIDF.dupes"
  rm -f "$PIDF.dupes"
}

start_loop() {
  iv=${REFRESH_INTERVAL:-3600}
  : > "$PIDF"
  if command -v setsid >/dev/null 2>&1; then
    setsid sh -c "echo \$\$ > '$PIDF'; while :; do sleep $iv; CCB_NO_LOOP=1 sh '$MODDIR/service.sh' >/dev/null 2>&1; done" >/dev/null 2>&1 &
  else
    refresh_loop >/dev/null 2>&1 &
    echo $! > "$PIDF"
  fi
  sleep 1
}

# ---- 主流程 ----
command -v iptables >/dev/null 2>&1 || { log "找不到 iptables，退出"; exit 1; }

n=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ $n -lt 30 ]; do
  sleep 3; n=$((n+1))
done

apply_rules
rot
log "启动完成，规则已应用"

if [ "$DYNAMIC_ENABLE" = 1 ] && [ "$CCB_NO_LOOP" != 1 ]; then
  kill_dupes
  if loop_alive; then
    log "刷新进程已在运行 pid=$(loop_pid)，跳过"
  else
    start_loop
    log "自动刷新已启动 pid=$(loop_pid) 间隔=${REFRESH_INTERVAL}s"
  fi
fi

# ---- 侦察进程 ----
detect_alive() {
  p=$(cat "$DPID" 2>/dev/null)
  [ -n "$p" ] || return 1
  kill -0 "$p" 2>/dev/null || return 1
  tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'detect\.sh' || return 1
  return 0
}

stop_detect() {
  p=$(cat "$DPID" 2>/dev/null)
  [ -n "$p" ] && kill -9 "$p" 2>/dev/null
  rm -f "$DPID"
}

if [ "$DETECT_ENABLE" = 1 ]; then
  if detect_alive; then
    log "侦察进程已在运行 pid=$(cat "$DPID")，跳过"
  else
    : > "$DPID"
    setsid sh "$MODDIR/detect.sh" >/dev/null 2>&1 &
    sleep 1
    log "侦察进程已启动 pid=$(cat "$DPID") 间隔=${DETECT_INTERVAL:-60}s"
  fi
else
  stop_detect
fi

# ---- 守护进程（v1.2.1）----
guard_alive() {
  p=$(cat "$GPID" 2>/dev/null)
  [ -n "$p" ] || return 1
  kill -0 "$p" 2>/dev/null || return 1
  tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'ccb-guard\.sh' || return 1
  return 0
}

if [ "${GUARD_ENABLE:-1}" = 1 ]; then
  if [ "$CCB_NO_LOOP" != 1 ]; then
    if guard_alive; then
      log "守护进程已在运行 pid=$(cat "$GPID")，跳过"
    else
      old=$(cat "$GPID" 2>/dev/null)
      [ -n "$old" ] && kill -9 "$old" 2>/dev/null
      : > "$GPID"
      setsid sh "$MODDIR/ccb-guard.sh" >/dev/null 2>&1 &
      sleep 1
      log "守护进程已启动 pid=$(cat "$GPID") 间隔=${GUARD_INTERVAL:-300}s"
    fi
  fi
else
  # 关掉守护：单次模式也要生效（否则改配置后守护还会继续跑）
  guard_alive && kill -9 "$(cat "$GPID")" 2>/dev/null
  rm -f "$GPID"
fi

# 单次模式（热加载/测试）在侦察处理完后再退出
[ "$CCB_NO_LOOP" = 1 ] && exit 0
