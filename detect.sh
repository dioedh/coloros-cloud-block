#!/system/bin/sh
# 上传目标侦察：只采样 socket 表并计数，不新增任何 DROP
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block
CFG=/data/adb/ccb-detect.cfg
LOG=/data/adb/ccb.log
CAND=/data/adb/ccb-candidates.tsv
IPF=/data/adb/ccb-ips
EXTRA=/data/adb/ccb-extra
DPID=/data/local/tmp/ccb-detect.pid
UIDC=/data/adb/ccb-detect-uids
WATCH=/data/adb/ccb-watch.tmp
OBS=/data/adb/ccb-detect.obs
RAW=/data/adb/ccb-detect.raw
CTR=/data/adb/ccb-detect.ctr
CNT=/data/adb/ccb-detect.counters
BBNS=/data/adb/magisk/busybox

log() { echo "$(date '+%F %T') [detect] $*" >> "$LOG"; }
echo $$ > "$DPID"

load_cfg() {
  [ -f "$MODDIR/config.conf" ] || return 0
  tr -d '\r' < "$MODDIR/config.conf" > "$CFG" 2>/dev/null
  if [ -s "$CFG" ]; then . "$CFG"; else . "$MODDIR/config.conf"; fi
}

is_v4() { echo "$1" | grep -Eq '^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+/?[0-9]*$'; }

skip_ip() {
  case "$1" in
    127.*|0.0.0.0|'') return 0 ;;
    ::|::1) return 0 ;;
    fe8*|fe9*|fea*|feb*|fc??:*|fd??:*|ff??:*) return 0 ;;
  esac
  echo "$1" | grep -Eq '^10[.]|^192[.]168[.]|^169[.]254[.]|^172[.](1[6-9]|2[0-9]|3[01])[.]|^100[.](6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])[.]' && return 0
  return 1
}

watch_uids() {
  : > "$WATCH"
  for u in $DETECT_UIDS; do echo "$u" >> "$WATCH"; done
  now=$(date +%s)
  mt=$(stat -c %Y "$UIDC" 2>/dev/null || echo 0)
  if [ ! -s "$UIDC" ] || [ $((now - mt)) -gt 3600 ] 2>/dev/null; then
    : > "$UIDC"
    for p in $DETECT_PKGS; do
      puid=$(pm list packages -U "$p" 2>/dev/null | awk '{print $2}' | cut -d: -f2 | head -1)
      [ -n "$puid" ] && echo "$puid" >> "$UIDC"
    done
  fi
  cat "$UIDC" >> "$WATCH" 2>/dev/null
  sort -u "$WATCH" -o "$WATCH"
}

pkg_of_uid() {
  awk -v u="$1" '$2 == "uid:"u {print $1; exit}' /data/adb/ccb-pkgmap 2>/dev/null
}

build_pkgmap() {
  pm list packages -U 2>/dev/null | sed 's/^package://' | awk '{print $1" "$2}' > /data/adb/ccb-pkgmap 2>/dev/null
}

# 采样：只记 uid 来自监视列表、目标不在现有黑名单的连接
scan() {
  proto=$1; shift
  ss "$@" 2>/dev/null | sed 1d > "$RAW"
  while IFS= read -r line; do
    peer=$(echo "$line" | awk '{print $5}')
    pid=$(echo "$line" | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2)
    [ -z "$peer" ] && continue
    [ -z "$pid" ] && continue
    case "$peer" in \*:*) continue ;; esac
    case "$peer" in
      \[*\]:*) ip=${peer#\[}; ip=${ip%\]*}; ip=${ip%:*};;
      *:*) ip=${peer%:*};;
      *) continue;;
    esac
    port=${peer##*:}
    ip=${ip#::ffff:}
    [ "$port" = 53 ] && continue
    [ -z "$ip" ] && continue
    uid=$(stat -c %u "/proc/$pid" 2>/dev/null)
    [ -z "$uid" ] && continue
    grep -qxF "$uid" "$WATCH" || continue
    skip_ip "$ip" && continue
    grep -qxF "$ip" "$IPF" 2>/dev/null && continue
    [ -f "$EXTRA" ] && grep -qxF "$ip" "$EXTRA" 2>/dev/null && continue
    is_v4 "$ip" || continue
    echo "$uid $ip $port $proto" >> "$OBS"
  done < "$RAW"
}

ensure_chain() {
  iptables -n -L ccb_detect >/dev/null 2>&1 || iptables -N ccb_detect 2>/dev/null
  iptables -C ccb_out -j ccb_detect 2>/dev/null || iptables -A ccb_out -j ccb_detect 2>/dev/null
}

counters() {
  iptables -nvL ccb_detect --line-numbers 2>/dev/null | awk '$1 ~ /^[0-9]+$/ {print $1, $3}' > "$CTR"
  iptables -S ccb_detect 2>/dev/null | grep '^-A' | awk -v f="$CTR" '
    BEGIN { sep = "|"; while ((getline l < f) > 0) { split(l, a, " "); c[a[1]] = a[2] } }
    {
      n++; uid=""; ip=""; port=""; proto="";
      for (i = 1; i <= NF; i++) {
        if ($i == "--uid-owner") uid = $(i+1);
        else if ($i == "-d") ip = $(i+1);
        else if ($i == "--dport") port = $(i+1);
        else if ($i == "-p") proto = $(i+1);
      }
      sub(/\/32$/, "", ip);
      print uid sep ip sep port sep proto, c[ n ]+0
    }' > "$CNT"
}

merge_and_add() {
  now=$(date +%s)
  ttl=$(( ${DETECT_TTL_DAYS:-30} * 86400 ))
  max=${DETECT_MAX:-50}
  # 旧候选：更新字节与命中，剔除过期
  awk -F'|' -v now="$now" -v ttl="$ttl" -v obs="$OBS" -v cnt="$CNT" '
    BEGIN {
      sep = "|"; OFS = "|"
      while ((getline l < obs) > 0) { split(l, a, " "); seen[a[1] sep a[2] sep a[3] sep a[4]] = 1 }
      while ((getline l < cnt) > 0) { split(l, a, " "); by[a[1]] = a[2] + 0 }
    }
    {
      key = $2 sep $4 sep $5 sep $6; b = $7 + 0; h = $8 + 0;
      if (key in by && by[key] > b) b = by[key];
      if (key in seen) { h++; delete seen[key] }
      if ((now - $1) > ttl) next;
      print $1,$2,$3,$4,$5,$6,b,h
    }' "$CAND" > "$CAND.n" 2>/dev/null
  mv "$CAND.n" "$CAND" 2>/dev/null
  # 已有 key 列表
  awk -F'|' 'BEGIN{OFS="|"} {print $2,$4,$5,$6}' "$CAND" 2>/dev/null | sort -u > "$OBS.k"
  # 新目标入表（超 max 只登记不挂计数规则）
  while read -r uid ip port proto; do
    [ -z "$uid" ] && continue
    [ -z "$ip" ] && continue
    key="$uid|$ip|$port|$proto"
    grep -qxF "$key" "$OBS.k" && continue
    pkg=$(pkg_of_uid "$uid")
    [ -z "$pkg" ] && pkg="uid$uid"
    echo "$now|$uid|$pkg|$ip|$port|$proto|0|1" >> "$CAND"
    echo "$key" >> "$OBS.k"
    rules=$(iptables -S ccb_detect 2>/dev/null | grep -c '^-A')
    if [ "$rules" -lt "$max" ] 2>/dev/null; then
      iptables -C ccb_detect -m owner --uid-owner "$uid" -d "$ip/32" -p "$proto" --dport "$port" -j RETURN 2>/dev/null || \
      iptables -A ccb_detect -m owner --uid-owner "$uid" -d "$ip/32" -p "$proto" --dport "$port" -j RETURN 2>/dev/null
    fi
    log "新候选 $pkg($uid) -> $ip:$port/$proto"
  done < "$OBS"
  # 超量保护：候选超过 200 行时只保留最近 200
  lines=$(wc -l < "$CAND" 2>/dev/null)
  if [ "${lines:-0}" -gt 200 ] 2>/dev/null; then
    tail -n 200 "$CAND" > "$CAND.n" && mv "$CAND.n" "$CAND"
  fi
  sort -u "$CAND" -o "$CAND" 2>/dev/null
}

while :; do
  load_cfg
  [ "${DETECT_ENABLE:-0}" = 1 ] || exit 0
  ensure_chain
  build_pkgmap
  watch_uids
  : > "$OBS"; : > "$RAW"
  scan tcp -tnp
  scan udp -unap
  sort -u "$OBS" -o "$OBS" 2>/dev/null
  counters
  merge_and_add
  [ "${DETECT_ONESHOT:-0}" = 1 ] && exit 0
  sleep "${DETECT_INTERVAL:-60}"
done
