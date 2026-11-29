#!/system/bin/sh
# 上传目标侦察：只采样 socket 表并计数，不新增任何 DROP
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block
CFG=/data/adb/ccb-detect.cfg
LOG=/data/adb/ccb.log
CAND=/data/adb/ccb-candidates.tsv
IPF=/data/adb/ccb-ips
EXTRA=/data/adb/ccb-extra
EXTRA_T=/data/adb/ccb-extra.ts
PLIST=/data/adb/ccb-promote.tmp
DPID=/data/local/tmp/ccb-detect.pid
UIDC=/data/adb/ccb-detect-uids
WATCH=/data/adb/ccb-watch.tmp
OBS=/data/adb/ccb-detect.obs
RAW=/data/adb/ccb-detect.raw
CTR=/data/adb/ccb-detect.ctr
CNT=/data/adb/ccb-detect.counters
PKMAP=/data/adb/ccb-pkgmap
PNEW=/data/adb/ccb-pkgmap.prev
NPMAP=/data/adb/ccb-newpkgs.tsv
NEWK=/data/adb/ccb-newpkg.k
BBNS=/data/adb/magisk/busybox

log() { echo "$(date '+%F %T') [detect] $*" >> "$LOG"; }

# 数值配置兜底（同 service.sh）：空值/非数字按默认，低于下限按下限，避免忙循环
cfg_num() { v=$1; d=$2; m=$3
  case "$v" in ''|*[!0-9]*) v=$d ;; esac
  [ "$v" -lt "$m" ] 2>/dev/null && v=$m
  echo "$v"
}
# 单次模式（自检/手动采样）不写 pid 文件：写了会把常驻进程的 pid 覆盖成已退出的 pid，
# 于是 service.sh 误判「侦察没在跑」又起一个，变成两个进程。
[ "${DETECT_ONESHOT:-0}" = 1 ] || echo $$ > "$DPID"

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
  # 新包观察名单也并进来，否则名单外的新应用采样不到
  if [ "${NEWPKG_ENABLE:-1}" = 1 ] && [ -f "$NPMAP" ]; then
    nw=$(date +%s)
    days=${NEWPKG_DAYS:-7}
    case "$days" in ''|*[!0-9]*) days=7 ;; esac
    ttl=$((days * 86400))
    while IFS='|' read -r u p ts net ip port proto; do
      [ -z "$u" ] && continue
      case "$ts" in ''|*[!0-9]*) continue ;; esac
      [ $((nw - ts)) -gt "$ttl" ] 2>/dev/null && continue
      echo "$u" >> "$WATCH"
    done < "$NPMAP"
  fi
  sort -u "$WATCH" -o "$WATCH"
}

pkg_of_uid() {
  awk -v u="$1" '$2 == "uid:"u {print $1; exit}' /data/adb/ccb-pkgmap 2>/dev/null
}

build_pkgmap() {
  # 先留下上一轮的包表，再重建本轮；两轮比对才能看出「新出现的包」
  if [ -s "$PKMAP" ]; then cp "$PKMAP" "$PNEW" 2>/dev/null; fi
  pm list packages -U 2>/dev/null | sed 's/^package://' | awk '{print $1" "$2}' > "$PKMAP" 2>/dev/null
}

# 新包：本轮有、上一轮没有的包，记进观察表并加入监视名单
mark_newpkgs() {
  [ "${NEWPKG_ENABLE:-1}" = 1 ] || return 0
  now=$(date +%s)
  # 自检专用探针：直接造一条新包记录，不走真实比对（真实比对照依赖安装新应用）
  if [ -n "${NEWPKG_PROBE_PKG:-}" ]; then
    pu=${NEWPKG_PROBE_UID:-2000}
    grep -q "^$pu|" "$NPMAP" 2>/dev/null || {
      echo "$pu|$NEWPKG_PROBE_PKG|$now|0|||" >> "$NPMAP"
      log "[newpkg] 探针记录 $NEWPKG_PROBE_PKG($pu)"
    }
  fi
  # 首次建立基线时整机包都算「新」，没有参考价值，跳过本轮标记
  if [ ! -s "$PNEW" ]; then
    log "[newpkg] 包表基线已建立，本轮不标记（下一轮开始比对）"
    return 0
  fi
  awk '{u=$2; sub(/uid:/,"",u); print $1"|"u}' "$PKMAP" 2>/dev/null | sort -u > "$PKMAP.k"
  awk '{u=$2; sub(/uid:/,"",u); print $1"|"u}' "$PNEW" 2>/dev/null | sort -u > "$PNEW.k"
  : > "$NEWK"
  while IFS='|' read -r p u; do
    [ -z "$u" ] && continue
    grep -qxF "$p|$u" "$PNEW.k" 2>/dev/null || echo "$p|$u" >> "$NEWK"
  done < "$PKMAP.k"
  while IFS='|' read -r p u; do
    [ -z "$u" ] && continue
    grep -q "^$u|" "$NPMAP" 2>/dev/null && continue
    echo "$u|$p|$now|0|||" >> "$NPMAP"
    log "[newpkg] 发现新包 $p($u)，已加入监视名单"
  done < "$NEWK"
}

# 首次联网：只补一次，往后同一条目不再改写
record_newnet() {
  u=$1; ip=$2; port=$3; proto=$4
  now=$(date +%s)
  awk -F'|' -v u="$u" -v now="$now" -v ip="$ip" -v port="$port" -v proto="$proto" '
    BEGIN { sep = "|"; OFS = "|" }
    {
      if ($1 == u && $4 == "0") { $4 = now; $5 = ip; $6 = port; $7 = proto }
      print $1,$2,$3,$4,$5,$6,$7
    }' "$NPMAP" > "$NPMAP.n" 2>/dev/null && mv "$NPMAP.n" "$NPMAP" 2>/dev/null
  nm=$(awk -F'|' -v u="$u" '$1 == u {print $2; exit}' "$NPMAP" 2>/dev/null)
  log "[newpkg] 首次联网 ${nm:-uid$u}($u) -> $ip:$port/$proto"
}

# 观察窗口外的条目自动清掉，避免名单无限增长
purge_newpkgs() {
  [ "${NEWPKG_ENABLE:-1}" = 1 ] || return 0
  [ -f "$NPMAP" ] || return 0
  now=$(date +%s)
  days=${NEWPKG_DAYS:-7}
  case "$days" in ''|*[!0-9]*) days=7 ;; esac
  ttl=$((days * 86400))
  awk -F'|' -v now="$now" -v ttl="$ttl" '
    BEGIN { sep = "|"; OFS = "|" }
    {
      if ($3 ~ /^[0-9]+$/ && (now - $3) > ttl) next
      print $1,$2,$3,$4,$5,$6,$7
    }' "$NPMAP" > "$NPMAP.n" 2>/dev/null && mv "$NPMAP.n" "$NPMAP" 2>/dev/null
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
    # 新包第一次往外连，单独记一条「首次联网」；只记一次
    if [ "${NEWPKG_ENABLE:-1}" = 1 ] && [ -f "$NPMAP" ]; then
      row=$(grep "^$uid|" "$NPMAP" 2>/dev/null | head -1)
      case "$row" in *"|0|"*) record_newnet "$uid" "$ip" "$port" "$proto" ;; esac
    fi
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
  max=$(cfg_num "${DETECT_MAX:-50}" 50 1)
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

# 自动晋升（v1.2.7）：候选命中次数与累计上传都达标，就写进追加名单并重建一次规则。
# 阈值、每轮条数、总开关都走 config.conf；追加名单自身封顶 200 条，防止长期膨胀。
auto_promote() {
  [ "${DETECT_AUTOPROMOTE:-1}" = 1 ] || return 0
  [ -s "$CAND" ] || return 0
  hits=$(cfg_num "${DETECT_PROMOTE_HITS:-3}" 3 1)
  bytes=$(cfg_num "${DETECT_PROMOTE_BYTES:-65536}" 65536 1024)
  lim=$(cfg_num "${DETECT_PROMOTE_MAX:-5}" 5 1)
  el=0
  [ -f "$EXTRA" ] && el=$(wc -l < "$EXTRA" 2>/dev/null)
  el=${el:-0}
  if [ "$el" -ge 200 ] 2>/dev/null; then
    log "追加名单已达 200 条，暂停自动晋升"
    return 0
  fi
  awk -F'|' -v h="$hits" -v b="$bytes" '
    $4 != "" && ($8 + 0) >= h && ($7 + 0) >= b { print $4 }' "$CAND" 2>/dev/null     | sort -u | head -n "$lim" > "$PLIST" 2>/dev/null
  [ -s "$PLIST" ] || { rm -f "$PLIST"; return 0; }
  n=0
  while read -r ip; do
    [ -z "$ip" ] && continue
    is_v4 "$ip" || continue
    skip_ip "$ip" && continue
    grep -qxF "$ip" "$IPF" 2>/dev/null && continue
    grep -qxF "$ip" "$EXTRA" 2>/dev/null && continue
    echo "$ip" >> "$EXTRA"
    [ -f "$EXTRA_T" ] || : > "$EXTRA_T"
    ts_now=$(date +%s)
    awk -v i="$ip" -v t="$ts_now" '$1 != i {print} END {print i, t}' "$EXTRA_T" > "$EXTRA_T.n" 2>/dev/null       && mv "$EXTRA_T.n" "$EXTRA_T" 2>/dev/null
    log "[auto] 自动晋升 $ip（命中≥$hits 次、上传≥$bytes 字节）"
    n=$((n+1))
  done < "$PLIST"
  rm -f "$PLIST"
  [ "$n" -eq 0 ] && return 0
  log "[auto] 本轮晋升 $n 个地址，重建规则"
  CCB_NO_LOOP=1 sh "$MODDIR/service.sh" >/dev/null 2>&1
}

# 追加名单时间戳维护（v1.2.8）：本轮仍在往外连的已晋升 IP 把时间戳推到 now，
# 没出现的保留旧值；service.sh 刷新时按 DETECT_PROMOTE_TTL_DAYS 裁剪。
touch_extra() {
  [ -f "$EXTRA" ] || return 0
  now=$(date +%s)
  cut -d' ' -f2 "$OBS" 2>/dev/null | sort -u > "$PLIST" 2>/dev/null
  : > "$EXTRA_T.n"
  while read -r ip; do
    [ -z "$ip" ] && continue
    ts=$(awk -v i="$ip" '$1 == i {print $2; exit}' "$EXTRA_T" 2>/dev/null)
    case "$ts" in ''|*[!0-9]*) ts=$now ;; esac
    grep -qxF "$ip" "$PLIST" 2>/dev/null && ts=$now
    echo "$ip $ts" >> "$EXTRA_T.n"
  done < "$EXTRA"
  rm -f "$PLIST"
  mv "$EXTRA_T.n" "$EXTRA_T" 2>/dev/null
}

while :; do
  load_cfg
  [ "${DETECT_ENABLE:-0}" = 1 ] || exit 0
  ensure_chain
  build_pkgmap
  mark_newpkgs
  purge_newpkgs
  watch_uids
  : > "$OBS"; : > "$RAW"
  scan tcp -tnp
  scan udp -unap
  sort -u "$OBS" -o "$OBS" 2>/dev/null
  counters
  merge_and_add
  touch_extra
  auto_promote
  [ "${DETECT_ONESHOT:-0}" = 1 ] && exit 0
  sleep "$(cfg_num "${DETECT_INTERVAL:-60}" 60 30)"
done
