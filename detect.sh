#!/system/bin/sh
umask 022
# v1.2.12：xtables 锁被别的模块（如 AGH）占住时，单次 -w 5 等不到就重试一次
ipw() { c=$1; shift; "$c" -w 5 "$@" 2>/dev/null; rc=$?; if [ "$rc" = 4 ]; then sleep 1; "$c" -w 5 "$@" 2>/dev/null; rc=$?; fi; return $rc; }
# jump_unique: 跳转只留一条（锁忙 rc=4 时不动，避免重复堆积）
jump_unique() {
  cmd=$1; src=$2; dst=$3; pos=${4:-A}; n=0
  while [ "$("$cmd" -w 5 -S "$src" 2>/dev/null | grep -cxF -- "-A $src -j $dst")" -gt 1 ] && [ "$n" -lt 100 ]; do
    "$cmd" -w 5 -D "$src" -j "$dst" 2>/dev/null || break
    n=$((n + 1))
  done
  "$cmd" -w 5 -C "$src" -j "$dst" 2>/dev/null; rc=$?
  if [ "$rc" = 0 ] && [ "$pos" = ADG ]; then
    # v1.5.1：已存在但可能还赖在旧的首位，位置不对就删掉重插（-S 行号 = 规则序号 + 1）
    ln=$("$cmd" -w 5 -S "$src" 2>/dev/null | grep -n -xF -- "-A $src -j ADGUARD_OUT" | head -1 | cut -d: -f1)
    case "$ln" in ''|*[!0-9]*) ln=0 ;; esac
    if [ "$ln" -gt 0 ]; then
      cur=$("$cmd" -w 5 -S "$src" 2>/dev/null | grep -n -xF -- "-A $src -j $dst" | head -1 | cut -d: -f1)
      case "$cur" in ''|*[!0-9]*) cur=0 ;; esac
      [ "$cur" = "$((ln + 1))" ] && return 0
      "$cmd" -w 5 -D "$src" -j "$dst" 2>/dev/null || return 1
      rc=1
    else
      return 0
    fi
  fi
  [ "$rc" = 0 ] && return 0
  [ "$rc" = 4 ] && return 4
  case "$pos" in
    I) "$cmd" -w 5 -I "$src" 1 -j "$dst" 2>/dev/null ;;
    ADG)
      # v1.5.1：给 AdGuard / 加速类模块让路，不抢规则位——插到 ADGUARD_OUT 跳转之后；
      # 没有该链（或查不到）就追加到链尾，宁可排后面也不占别人的位。
      # 注意 -S 第一行是 -P 策略行，所以 grep -n 的行号正好等于 -I 需要的位置。
      ln=$("$cmd" -w 5 -S "$src" 2>/dev/null | grep -n -xF -- "-A $src -j ADGUARD_OUT" | head -1 | cut -d: -f1)
      case "$ln" in ''|*[!0-9]*) ln=0 ;; esac
      if [ "$ln" -gt 0 ]; then
        "$cmd" -w 5 -I "$src" "$ln" -j "$dst" 2>/dev/null || "$cmd" -w 5 -A "$src" -j "$dst" 2>/dev/null
      else
        "$cmd" -w 5 -A "$src" -j "$dst" 2>/dev/null
      fi
      ;;
    *) "$cmd" -w 5 -A "$src" -j "$dst" 2>/dev/null ;;
  esac
}

# 上传目标侦察：只采样 socket 表并计数，不新增任何 DROP
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block
CFG=/data/adb/coloros-cloud-block/detect.cfg
LOG=/data/adb/coloros-cloud-block/log
CAND=/data/adb/coloros-cloud-block/candidates.tsv
IPF=/data/adb/coloros-cloud-block/ips
EXTRA=/data/adb/coloros-cloud-block/extra
EXTRA_T=/data/adb/coloros-cloud-block/extra.ts
PLIST=/data/adb/coloros-cloud-block/promote.tmp
DPID=/data/local/tmp/ccb-detect.pid
GPID=/data/local/tmp/ccb-sentinel.pid
UIDC=/data/adb/coloros-cloud-block/detect-uids
# v1.5.21：这是必留的监视清单，不是临时文件，改名去掉 .tmp（检测项按 *.tmp 判残留，长期误报）。
rm -f /data/adb/coloros-cloud-block/watch.tmp 2>/dev/null
WATCH=/data/adb/coloros-cloud-block/watch
OBS=/data/adb/coloros-cloud-block/detect.obs
RAW=/data/adb/coloros-cloud-block/detect.raw
CTR=/data/adb/coloros-cloud-block/detect.ctr
CNT=/data/adb/coloros-cloud-block/detect.counters
CTR6=/data/adb/coloros-cloud-block/detect.ctr6
CNT6=/data/adb/coloros-cloud-block/detect.counters6
SYNC=/data/adb/coloros-cloud-block/detect.keys
LOCKD=/data/adb/coloros-cloud-block/detect.lock
PKMAP=/data/adb/coloros-cloud-block/pkgmap
PNEW=/data/adb/coloros-cloud-block/pkgmap.prev
NPMAP=/data/adb/coloros-cloud-block/newpkgs.tsv
NEWK=/data/adb/coloros-cloud-block/newpkg.k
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
is_v6() { case "$1" in *:*) return 0 ;; *) return 1 ;; esac; }
v6on() {
  [ "${IPV6_ENABLE:-0}" = 1 ] || { echo n; return 0; }
  command -v ip6tables >/dev/null 2>&1 && echo y || echo n
}

skip_ip() {
  case "$1" in
    127.*|0.0.0.0|'') return 0 ;;
    ::|::1) return 0 ;;
    fe8*|fe9*|fea*|feb*|fc??:*|fd??:*|ff??:*) return 0 ;;
    # 与 service.sh 同一口径：198.18.0.0/15 是 Clash/mihomo 的 fake-ip 池，不是真目标，
    # 混进候选表会灌满 candidates.tsv 并让规则数虚高。
    198.18.*|198.19.*) return 0 ;;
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
      puid=$(pkg_uid_of "$p")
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
  # 采样排除名单（v1.6.7）：用户自己的节点池/代理工具不是云控，混进来会刷满候选表
  if [ -n "${DETECT_SKIP_UIDS:-}" ]; then
    for su in $DETECT_SKIP_UIDS; do
      awk -v s="$su" '$1 != s' "$WATCH" > "$WATCH.t" 2>/dev/null && mv "$WATCH.t" "$WATCH"
    done
  fi
}

# 包名 → uid，读权威包表。pm list packages -U 对 platform 共享 uid 的包（如
# com.coloros.regservice）根本不列出，用它查会得到一个空 uid，那个包的流量就永远采不到。
pkg_uid_of() {
  awk -v p="$1" '$1 == p {print $2; exit}' /data/system/packages.list 2>/dev/null
}

pkg_of_uid() {
  awk -v u="$1" '$2 == u {print $1; exit}' /data/system/packages.list 2>/dev/null
}

build_pkgmap() {
  # 先留上一轮的包表，再重建本轮，两轮比对才能看出「新出现的包」
  if [ -s "$PKMAP" ]; then cp "$PKMAP" "$PNEW" 2>/dev/null; fi
  awk '{print $1" "$2}' /data/system/packages.list 2>/dev/null > "$PKMAP" 2>/dev/null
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
      \[*\]:*) ip=${peer%:*}; ip=${ip#\[}; ip=${ip%\]};;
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
    if is_v4 "$ip"; then :; elif [ "$(v6on)" = y ] && is_v6 "$ip"; then :; else continue; fi
    # 新包第一次往外连，单独记一条「首次联网」；只记一次
    if [ "${NEWPKG_ENABLE:-1}" = 1 ] && [ -f "$NPMAP" ]; then
      row=$(grep "^$uid|" "$NPMAP" 2>/dev/null | head -1)
      case "$row" in *"|0|"*) record_newnet "$uid" "$ip" "$port" "$proto" ;; esac
    fi
    echo "$uid $ip $port $proto" >> "$OBS"
  done < "$RAW"
}

ensure_chain() {
  ipw iptables -n -L ccb_detect >/dev/null 2>&1 || ipw iptables -N ccb_detect 2>/dev/null
  # v1.5.23：插到链首，否则排在 REJECT 之后，被拦目标根本进不了计数链
  jump_unique iptables ccb_out ccb_detect I
  if [ "$(v6on)" = y ]; then
    ipw ip6tables -n -L ccb6_detect >/dev/null 2>&1 || ipw ip6tables -N ccb6_detect 2>/dev/null
    jump_unique ip6tables ccb6_out ccb6_detect A
  fi
}

# 挂一条计数规则：只按 uid + 目的 IP 匹配（v1.2.10）。
# 以前带 -p/--dport，同一 IP 换端口就被拆成多条候选、字节各自摊薄，永远到不了晋升阈值。
add_rule() {
  u=$1; ip=$2
  case "$ip" in
    *:*) [ "$(v6on)" = y ] || return 0
         ip6tables -w 5 -C ccb6_detect -m owner --uid-owner "$u" -d "$ip/128" -j RETURN 2>/dev/null; rc=$?
         [ "$rc" = 1 ] && ip6tables -w 5 -A ccb6_detect -m owner --uid-owner "$u" -d "$ip/128" -j RETURN 2>/dev/null ;;
    *)   iptables -w 5 -C ccb_detect -m owner --uid-owner "$u" -d "$ip/32" -j RETURN 2>/dev/null; rc=$?
         [ "$rc" = 1 ] && iptables -w 5 -A ccb_detect -m owner --uid-owner "$u" -d "$ip/32" -j RETURN 2>/dev/null ;;
  esac
}

# 单条链的计数导出：uid|ip|端口|协议|字节
cnt_one() {
  cmd=$1; ch=$2; ct=$3; cn=$4
  ipw "$cmd" -nvL "$ch" --line-numbers 2>/dev/null | awk '$1 ~ /^[0-9]+$/ {print $1, $3}' > "$ct"
  ipw "$cmd" -S "$ch" 2>/dev/null | grep '^-A' | awk -v f="$ct" '
    BEGIN { sep = "|"; while ((getline l < f) > 0) { split(l, a, " "); c[a[1]] = a[2] } }
    {
      n++; uid=""; ip=""; port=""; proto="";
      for (i = 1; i <= NF; i++) {
        if ($i == "--uid-owner") uid = $(i+1);
        else if ($i == "-d") ip = $(i+1);
        else if ($i == "--dport") port = $(i+1);
        else if ($i == "-p") proto = $(i+1);
      }
      sub(/\/32$/, "", ip); sub(/\/128$/, "", ip);
      if (uid == "" || ip == "") next;
      print uid sep ip sep port sep proto sep (c[ n ] + 0)
    }' > "$cn" 2>/dev/null
}

counters() {
  cnt_one iptables ccb_detect "$CTR" "$CNT"
  if [ "$(v6on)" = y ]; then
    cnt_one ip6tables ccb6_detect "$CTR6" "$CNT6"
    [ -s "$CNT6" ] && cat "$CNT6" >> "$CNT"
  fi
}

merge_and_add() {
  now=$(date +%s)
  # 与其它数值项统一走 cfg_num 兜底：写错成非数字时 `$(())` 会直接报错中断整轮采样
  ttl=$(( $(cfg_num "${DETECT_TTL_DAYS:-30}" 30 1) * 86400 ))
  max=$(cfg_num "${DETECT_MAX:-50}" 50 1)
  # 观测集合按 uid|ip 去重（端口不再参与 key）
  awk 'BEGIN{sep="|"} {print $1 sep $2}' "$OBS" 2>/dev/null | sort -u > "$SYNC"
  # 计数按 uid|ip 汇总：老规则按端口拆开的多条累加起来
  awk -F'|' '{k=$1"|"$2; b[k]+=$5} END {for (k in b) print k, b[k]}' "$CNT" 2>/dev/null > "$CNT.k"
  awk -F'|' -v now="$now" -v ttl="$ttl" -v obs="$SYNC" -v cnt="$CNT.k" '
    BEGIN {
      sep = "|"; OFS = "|"
      while ((getline l < obs) > 0) seen[l] = 1
      while ((getline l < cnt) > 0) { split(l, a, " "); by[a[1]] = a[2] + 0 }
    }
    {
      key = $2 sep $4; b = $7 + 0; h = $8 + 0;
      if (key in by && by[key] > b) b = by[key];
      if (key in seen) { h++; delete seen[key] }
      if ((now - $1) > ttl) next;
      print $1, $2, $3, $4, "*", "*", b, h
    }' "$CAND" > "$CAND.n" 2>/dev/null
  mv "$CAND.n" "$CAND" 2>/dev/null
  # 已有 key 列表
  awk -F'|' 'BEGIN{OFS="|"} {print $2,$4}' "$CAND" 2>/dev/null | sort -u > "$SYNC.k"
  # 新目标入表（超 max 只登记不挂计数规则）
  while IFS='|' read -r uid ip; do
    [ -z "$uid" ] && continue
    [ -z "$ip" ] && continue
    key="$uid|$ip"
    grep -qxF "$key" "$SYNC.k" && continue
    pkg=$(pkg_of_uid "$uid")
    [ -z "$pkg" ] && pkg="uid$uid"
    echo "$now|$uid|$pkg|$ip|*|*|0|1" >> "$CAND"
    echo "$key" >> "$SYNC.k"
    rules=$(ipw iptables -S ccb_detect 2>/dev/null | grep -c '^-A')
    [ "$(v6on)" = y ] && rules=$(( rules + $(ipw ip6tables -S ccb6_detect 2>/dev/null | grep -c '^-A') ))
    if [ "$rules" -lt "$max" ] 2>/dev/null; then add_rule "$uid" "$ip"; fi
    log "新候选 $pkg($uid) -> $ip"
  done < "$SYNC"
  # 超量保护：候选超过 200 行时只保留最近 200
  lines=$(wc -l < "$CAND" 2>/dev/null)
  if [ "${lines:-0}" -gt 200 ] 2>/dev/null; then
    tail -n 200 "$CAND" > "$CAND.n" && mv "$CAND.n" "$CAND"
  fi
  sort -u "$CAND" -o "$CAND" 2>/dev/null
}

# 规则与候选表对齐（v1.2.10）：候选过期或被删掉后摘掉对应计数规则；老的分端口规则换成 uid+IP 一条，
# 免得链越堆越长、字节被摊薄。
sync_one() {
  cmd=$1; ch=$2
  ipw "$cmd" -S "$ch" 2>/dev/null | grep -- "^-A $ch " | sed "s|^-A $ch ||" | while read -r spec; do
    [ -z "$spec" ] && continue
    uid=$(echo "$spec" | awk '{for (i = 1; i <= NF; i++) if ($i == "--uid-owner") print $(i+1)}')
    ipf=$(echo "$spec" | awk '{for (i = 1; i <= NF; i++) if ($i == "-d") print $(i+1)}')
    [ -z "$uid" ] && continue
    [ -z "$ipf" ] && continue
    ip=${ipf%/*}
    if grep -qxF "$uid|$ip" "$SYNC.k"; then
      case "$spec" in
        *--dport*)
          ipw "$cmd" -D "$ch" $spec 2>/dev/null
          add_rule "$uid" "$ip" ;;
      esac
      continue
    fi
    ipw "$cmd" -D "$ch" $spec 2>/dev/null
  done
}

sync_rules() {
  sync_one iptables ccb_detect
  [ "$(v6on)" = y ] && sync_one ip6tables ccb6_detect
  return 0
}

# 自动晋升（v1.2.7）：候选命中次数与累计上传都达标，就写进追加名单并重建一次规则。
# 阈值、每轮条数、总开关都走 config.conf；追加名单自身封顶 200 条，防止长期膨胀。
auto_promote() {
  [ "${DETECT_AUTOPROMOTE:-0}" = 1 ] || return 0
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
    if is_v4 "$ip"; then :; elif [ "$(v6on)" = y ] && is_v6 "$ip"; then :; else continue; fi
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

# v1.5.18：detect 与 guard 互保。guard 每 GUARD_INTERVAL 看 detect/刷新循环是否失活并重建；
# 这里反向看 guard。否则 guard 被杀后，最长要等 REFRESH_INTERVAL（默认 3600s）才有人补位，
# 这段时间模块没有任何自愈能力。
guard_keepalive() {
  p=$(cat "$GPID" 2>/dev/null)
  if [ -n "$p" ] && kill -0 "$p" 2>/dev/null && tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'ccb-guard\.sh'; then
    return 0
  fi
  [ -n "$p" ] && kill -9 "$p" 2>/dev/null
  # 与 service.sh 的补位竞争：热加载时两边同时发现「守护死了」会各拉一个，留下两个 guard。
  # 先让出 2 秒再看一眼，如果对方已经拉起来就收手。
  sleep 2
  p=$(cat "$GPID" 2>/dev/null)
  if [ -n "$p" ] && kill -0 "$p" 2>/dev/null && tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'ccb-guard\.sh'; then
    return 0
  fi
  : > "$GPID"
  setsid sh "$MODDIR/ccb-guard.sh" >/dev/null 2>&1 &
  sleep 1
  echo "$(date '+%F %T') [detect] 守护进程失活，已补启动 pid=$(cat "$GPID" 2>/dev/null)" >> "$LOG"
}

while :; do
  load_cfg
  [ "${DETECT_ENABLE:-0}" = 1 ] || exit 0
  # 互斥：常驻进程与单次模式（自检/手动采样）共用 OBS/RAW/CAND，同时跑会互相清空采样结果
  n=0
  while ! mkdir "$LOCKD" 2>/dev/null; do
    lpid=$(cat "$LOCKD/pid" 2>/dev/null)
    if [ -n "$lpid" ] && ! kill -0 "$lpid" 2>/dev/null; then rm -rf "$LOCKD"; continue; fi
    n=$((n+1)); [ "$n" -ge 90 ] && { rm -rf "$LOCKD"; mkdir "$LOCKD" 2>/dev/null; break; }
    sleep 1
  done
  echo $$ > "$LOCKD/pid" 2>/dev/null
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
  sync_rules
  touch_extra
  auto_promote
  rm -rf "$LOCKD"
  guard_keepalive
  [ "${DETECT_ONESHOT:-0}" = 1 ] && exit 0
  sleep "$(cfg_num "${DETECT_INTERVAL:-60}" 60 30)"
done
