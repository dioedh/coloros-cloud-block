#!/system/bin/sh
# v1.5.1：开机服务的 umask 是 000，重建出来的 ccb-live.txt / pid 会变成 666（任何应用可改），
# 统一收紧到 022，新建文件为 644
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

# coloros-cloud-block 启动脚本：建链、灌规则、起自动刷新、侦察与守护（v1.2.12）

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
EXTRA_T=/data/adb/ccb-extra.ts
CAND=/data/adb/ccb-candidates.tsv
DOH=/data/adb/ccb-doh.tmp
DPID=/data/local/tmp/ccb-detect.pid
GPID=/data/local/tmp/ccb-sentinel.pid
VPID=/data/local/tmp/ccb-volkey.pid
STAT=/data/adb/ccb-status
PIDF=/data/local/tmp/ccb-refresh.pid
BBNS=/data/adb/magisk/busybox

CO=ccb_out
CI=ccb_in
C6O=ccb6_out
C6I=ccb6_in

log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

# 数值配置兜底：空值或非数字按默认，低于下限按下限。
# 没有这层兜底时，REFRESH_INTERVAL=0 会让刷新循环变成忙循环（每秒重解析一次域名），
# DETECT_INTERVAL=0 会让侦察进程常驻吃 CPU。
cfg_num() { v=$1; d=$2; m=$3
  case "$v" in ''|*[!0-9]*) v=$d ;; esac
  [ "$v" -lt "$m" ] 2>/dev/null && v=$m
  echo "$v"
}

# 日志轮转：先按 300 行，再按 50 行，最后按字节硬截断 LOG_MAX
rot() {
  [ -f "$LOG" ] || return 0
  max=$(cfg_num "${LOG_MAX:-131072}" 131072 4096)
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

# 域名的 AAAA 记录（v1.2.9）：Magisk busybox 的 nslookup 只回 A 记录，本机 ping6 又解析不了域名，
# 所以 v6 改走 DoH 的 JSON 接口（默认阿里，失败退 DNSPod）。只在 IPV6_ENABLE=1 且 IPV6_DOH=1 时查，
# 查不到就跳过，不影响 v4 规则。
doh_get() {
  u=$1; to=$(cfg_num "${IPV6_DOH_TIMEOUT:-6}" 6 2)
  rm -f "$DOH"
  if command -v curl >/dev/null 2>&1; then
    curl -s -m "$to" -H 'accept: application/dns-json' "$u" > "$DOH" 2>/dev/null
  elif [ -x "$BBNS" ]; then
    "$BBNS" wget -qO- -T "$to" --header 'accept: application/dns-json' "$u" > "$DOH" 2>/dev/null
  fi
  [ -s "$DOH" ] && return 0
  return 1
}

resolve6() {
  h=$1
  [ "$IPV6_ENABLE" = 1 ] || return 0
  [ "$IPV6_DOH" = 1 ] || return 0
  have6 || return 0
  u="${IPV6_DOH_URL:-https://dns.alidns.com/resolve}?name=$h&type=AAAA"
  if ! doh_get "$u"; then
    u="${IPV6_DOH_FALLBACK:-https://doh.pub/dns-query}?name=$h&type=AAAA"
    if ! doh_get "$u"; then
      log "[v6] $h 的 AAAA 查询失败（DoH 两家都没回）"
      return 0
    fi
  fi
  tr -d ' \n' < "$DOH" 2>/dev/null | grep -o '"type":28,"data":"[^"]*"' | cut -d'"' -f6
  rm -f "$DOH"
}

is_v4() { echo "$1" | grep -Eq '^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+/?[0-9]*$'; }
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

# 追加名单过期裁剪（v1.2.8）：DETECT_PROMOTE_TTL_DAYS 天没有流量命中的 IP 自动移出名单，
# 时间戳由 detect.sh 每轮刷新到 /data/adb/ccb-extra.ts。没有时间戳的老条目按「现在」起算。
prune_extra() {
  [ -f "$EXTRA" ] || { rm -f "$EXTRA_T"; return 0; }
  ttl_=${DETECT_PROMOTE_TTL_DAYS:-30}
  case "$ttl_" in ''|*[!0-9]*) ttl_=30 ;; esac
  [ "$ttl_" -gt 0 ] 2>/dev/null || return 0
  now=$(date +%s)
  ttl=$((ttl_ * 86400))
  : > "$EXTRA.k"
  : > "$EXTRA_T.k"
  while read -r ip; do
    [ -z "$ip" ] && continue
    ts=$(awk -v i="$ip" '$1 == i {print $2; exit}' "$EXTRA_T" 2>/dev/null)
    case "$ts" in ''|*[!0-9]*) ts=$now ;; esac
    if [ $((now - ts)) -gt "$ttl" ] 2>/dev/null; then
      log "[extra] 过期移除 $ip（超过 ${ttl_} 天没再出现流量）"
      continue
    fi
    echo "$ip" >> "$EXTRA.k"
    echo "$ip $ts" >> "$EXTRA_T.k"
  done < "$EXTRA"
  mv "$EXTRA.k" "$EXTRA" 2>/dev/null
  if [ -s "$EXTRA_T.k" ]; then mv "$EXTRA_T.k" "$EXTRA_T" 2>/dev/null; else rm -f "$EXTRA_T.k" "$EXTRA_T"; fi
}

ensure_chains() {
  ipw iptables -n -L $CO >/dev/null 2>&1 || ipw iptables -N $CO
  ipw iptables -n -L $CI >/dev/null 2>&1 || ipw iptables -N $CI
  # v1.2.12 共存：AGH/Clash 等模块会往 OUTPUT 头部插链，这里把我们的跳转清成唯一一条并放回首位，
  # 否则它们的 NFQUEUE/RETURN 规则会先于我们的 DROP 生效
  jump_unique iptables OUTPUT $CO ADG
  jump_unique iptables INPUT $CI I
  if [ "$IPV6_ENABLE" = 1 ] && have6; then
    ipw ip6tables -n -L $C6O >/dev/null 2>&1 || ipw ip6tables -N $C6O
    ipw ip6tables -n -L $C6I >/dev/null 2>&1 || ipw ip6tables -N $C6I
    jump_unique ip6tables OUTPUT $C6O ADG
    jump_unique ip6tables INPUT $C6I I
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
  # 用户从候选表确认后写入的追加名单（先按 TTL 裁一次，过期的不再进规则）
  prune_extra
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
      for ip in $(resolve6 "$h"); do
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
      # 动态表上限（DYNAMIC_MAX）：本轮解析到的地址优先保留，剩下的按时间新→旧补，
      # 超出上限就丢掉最旧的，避免粘性缓存把规则数越堆越多、波及到共用的边缘节点
      max_=${DYNAMIC_MAX:-24}
      case "$max_" in ''|*[!0-9]*) max_=24 ;; esac
      dlines=$(wc -l < "$DYN" 2>/dev/null); dlines=${dlines:-0}
      if [ "$dlines" -gt "$max_" ] 2>/dev/null; then
        awk -v now="$now" '{ if ($2 == now) print 0, $0; else print 1, $0 }' "$DYN" | sort -k1,1n -k3,3nr | head -n "$max_" | cut -d' ' -f2- > "$DYN.k" 2>/dev/null
        [ -s "$DYN.k" ] && mv "$DYN.k" "$DYN"
        awk 'NR == FNR { keep[$1] = 1; next } ($1 in keep)' "$DYN" "$DYN_CUR" > "$DYN_CUR.t" 2>/dev/null
        [ -s "$DYN_CUR.t" ] && mv "$DYN_CUR.t" "$DYN_CUR"
        sticky=$(( $(wc -l < "$DYN_CUR" 2>/dev/null) - $(awk -v now="$now" '$2 == now' "$DYN" 2>/dev/null | wc -l) ))
        [ "$sticky" -lt 0 ] 2>/dev/null && sticky=0
        log "动态表超出上限 ${max_} 条，已裁到 $(wc -l < "$DYN" 2>/dev/null) 条（本轮解析到的优先）"
      fi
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
  # 终止动作：REJECT 让连接立刻失败，避免 DROP 黑洞造成应用反复重连。
  # 实测本机 OUTPUT 路径下 tcp-reset 并不缩短失败时间（仍等 3s 超时），
  # 而 icmp-port-unreachable 约 1ms 就失败，所以统一用后者。
  if [ "${REJECT_ENABLE:-1}" = 1 ]; then
    JT='-j REJECT --reject-with icmp-port-unreachable'
  else
    JT='-j DROP'
  fi
  ensure_chains
  collect_ips
  v6d=$(grep -c ':' "$IPF" 2>/dev/null); v6d=${v6d:-0}

  # 记录上一轮命中再清零，日志里留下历史，便于判断静态 IP 是否过期
  hi=$(ipw iptables -nvL $CO 2>/dev/null | awk '$1 > 0 && ($3 == "DROP" || $3 == "REJECT") {printf "%s:%s ", $NF, $1}')
  [ -n "$hi" ] && log "上轮命中: $hi"

  ipw iptables -F $CO 2>/dev/null; fco=$?
  ipw iptables -F $CI 2>/dev/null; fci=$?

  if [ "$IPV6_ENABLE" = 1 ] && have6; then
    ipw ip6tables -F $C6O 2>/dev/null
    ipw ip6tables -F $C6I 2>/dev/null
  elif have6; then
    # 从开改关：摘跳转、删链，避免配置写 0 但 v6 还在拦
    ipw ip6tables -D OUTPUT -j $C6O 2>/dev/null
    ipw ip6tables -D INPUT  -j $C6I 2>/dev/null
    ipw ip6tables -F ccb6_uid 2>/dev/null; ipw ip6tables -X ccb6_uid 2>/dev/null
    ipw ip6tables -F $C6O 2>/dev/null; ipw ip6tables -X $C6O 2>/dev/null
    ipw ip6tables -F $C6I 2>/dev/null; ipw ip6tables -X $C6I 2>/dev/null
  fi

  # 清空失败（锁被占 rc=4）就别往下灌：否则新规则加不上、旧规则还在，状态和实际对不上
  if [ "$fco" != 0 ] || [ "$fci" != 0 ]; then
    log "[skip] 清空规则失败（rc=$fco/$fci，锁被占），本轮保留上一轮规则"
    return 0
  fi

  v4=0; v6=0
  while IFS= read -r ip; do
    [ -z "$ip" ] && continue
    if is_v4 "$ip"; then
      ipw iptables -A $CO -d "$ip" $JT 2>/dev/null && v4=$((v4+1))
      ipw iptables -A $CI -s "$ip" -j DROP 2>/dev/null
    elif is_v6 "$ip" && [ "$IPV6_ENABLE" = 1 ] && have6; then
      ipw ip6tables -A $C6O -d "$ip" -j DROP 2>/dev/null && v6=$((v6+1))
      ipw ip6tables -A $C6I -s "$ip" -j DROP 2>/dev/null
    fi
  done < "$IPF"

  u=0; u6=0
  v6on=n
  if [ "$IPV6_ENABLE" = 1 ] && have6; then v6on=y; fi
  # 注意：BLOCK_UIDS 常写成多行字符串，空值时仍含换行，必须先去空白再判断
  if [ -n "$(echo $BLOCK_UIDS)" ] || [ "$PKG_BLOCK_ENABLE" = 1 ]; then
    ipw iptables -n -L ccb_uid >/dev/null 2>&1 || ipw iptables -N ccb_uid 2>/dev/null
    jump_unique iptables $CO ccb_uid I
    ipw iptables -F ccb_uid 2>/dev/null
    if [ "$v6on" = y ]; then
      # v1.2.9：按 uid 断网同步到 v6，否则同一个进程换成 v6 连接就绕过去了
      ipw ip6tables -n -L ccb6_uid >/dev/null 2>&1 || ipw ip6tables -N ccb6_uid 2>/dev/null
      jump_unique ip6tables $C6O ccb6_uid I
      ipw ip6tables -F ccb6_uid 2>/dev/null
    fi
    for id in $BLOCK_UIDS; do
      case "$id" in ''|*[!0-9]*) continue ;; esac
      ipw iptables -A ccb_uid -m owner --uid-owner "$id" $JT && u=$((u+1))
      [ "$v6on" = y ] && ipw ip6tables -A ccb6_uid -m owner --uid-owner "$id" -j DROP 2>/dev/null && u6=$((u6+1))
    done
    if [ "$PKG_BLOCK_ENABLE" = 1 ]; then
      for p in $PKG_LIST; do
        puid=$(pm list packages -U "$p" 2>/dev/null | awk '{print $2}' | cut -d ':' -f 2 | head -1)
        [ -z "$puid" ] && continue
        ipw iptables -A ccb_uid -m owner --uid-owner "$puid" $JT && u=$((u+1))
        [ "$v6on" = y ] && ipw ip6tables -A ccb6_uid -m owner --uid-owner "$puid" -j DROP 2>/dev/null && u6=$((u6+1))
      done
    fi
  else
    # 从开改成关：摘跳转、清空并删掉空链，避免残留继续断网
    ipw iptables -D $CO -j ccb_uid 2>/dev/null
    ipw iptables -F ccb_uid 2>/dev/null; ipw iptables -X ccb_uid 2>/dev/null
    if have6; then
      ipw ip6tables -D $C6O -j ccb6_uid 2>/dev/null
      ipw ip6tables -F ccb6_uid 2>/dev/null; ipw ip6tables -X ccb6_uid 2>/dev/null
    fi
  fi

  # 侦察链：只计数不丢包，挂在 ccb_out 末尾（RETURN 回原链继续）
  if [ "$DETECT_ENABLE" = 1 ]; then
    ipw iptables -n -L ccb_detect >/dev/null 2>&1 || ipw iptables -N ccb_detect 2>/dev/null
    jump_unique iptables $CO ccb_detect A
  else
    ipw iptables -D $CO -j ccb_detect 2>/dev/null
    ipw iptables -F ccb_detect 2>/dev/null; ipw iptables -X ccb_detect 2>/dev/null
    if have6; then
      ipw ip6tables -D $C6O -j ccb6_detect 2>/dev/null
      ipw ip6tables -F ccb6_detect 2>/dev/null; ipw ip6tables -X ccb6_detect 2>/dev/null
    fi
  fi

  v4a=$(ipw iptables -S $CO 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')
  v6a=$(ipw ip6tables -S $C6O 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')
  v4a=${v4a:-0}; v6a=${v6a:-0}
  {
    echo "updated=$(date '+%F %T')"
    echo "v4_rules=$v4a"
    echo "v6_rules=$v6a"
    echo "pkg_block=$PKG_BLOCK_ENABLE"
    echo "uid_rules=$u"
    echo "uid6_rules=$u6"
    echo "dyn_total=${dyn_total:-0}"
    echo "dyn_sticky=$sticky"
    echo "v6_dyn=$v6d"
    echo "detect=${DETECT_ENABLE:-0}"
  } > "$STAT"

  log "规则已刷新：v4=$v4a(本轮新增$v4) v6=$v6a(本轮新增$v6,v6源=$v6d) 整包=$PKG_BLOCK_ENABLE(u=$u u6=$u6) 动态=${dyn_total:-0}(缓存$sticky)"
}

refresh_loop() {
  while :; do
    sleep "$(cfg_num "${REFRESH_INTERVAL:-3600}" 3600 30)"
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
  cat "/proc/$p/cmdline" 2>/dev/null | tr '\0' ' ' | grep -q 'service\.sh' || return 1
  return 0
}

# 判断 pid 是否真的是「本模块的刷新循环 shell」，三道闸任一不满足就绝不碰：
#   1) pid 必须 > 1（init 及其名下进程永远不是我们的循环，杀它们等于杀全机）
#   2) /proc/pid/cmdline 必须含 service.sh
#   3) cmdline 必须含 while（那是 start_loop 的 -c 命令串；一次性执行的 service.sh 没有它）
is_refresh_loop() {
  q="$1"
  case "$q" in ''|*[!0-9]*) return 1 ;; esac
  [ "$q" -gt 1 ] || return 1
  [ "$q" = "$$" ] && return 1
  kill -0 "$q" 2>/dev/null || return 1
  cl=$(tr '\0' ' ' < "/proc/$q/cmdline" 2>/dev/null)
  case "$cl" in *service.sh*) ;; *) return 1 ;; esac
  case "$cl" in *while*) ;; *) return 1 ;; esac
  return 0
}

# 清掉不是当前 pid 的其他刷新循环（历史上出现过两条循环并存）
# 注意：候选取自「某个 sleep 的父 pid」，而孤儿 sleep 会被 init 收养（父 pid=1），
#       所以每个候选都必须过 is_refresh_loop；杀子进程时也硬性排除 pid<=1。
kill_dupes() {
  keep=$(loop_pid)
  iv=$(cfg_num "${REFRESH_INTERVAL:-3600}" 3600 30)
  ps -A -o PID,PPID,ARGS 2>/dev/null | awk -v iv="$iv" '$3 == "sleep" && $4 == iv {print $2}' | sort -u > "$PIDF.dupes"
  while read -r p; do
    [ -z "$p" ] && continue
    [ "$p" = "$keep" ] && continue
    if ! is_refresh_loop "$p"; then
      log "跳过非本模块循环 pid=$p"
      continue
    fi
    # 先 STOP 冻结循环 shell（否则杀了 sleep 它会立即再起一个），再杀子进程，最后 -9 本体
    kill -STOP "$p" 2>/dev/null
    ps -A -o PID,PPID 2>/dev/null | awk -v pp="$p" '$2 == pp && $1 > 1 {print $1}' | while read -r c; do
      [ "$c" -gt 1 ] 2>/dev/null || continue
      kill -9 "$c" 2>/dev/null
    done
    kill -9 "$p" 2>/dev/null
    sleep 1
    log "清理重复刷新循环 pid=$p"
  done < "$PIDF.dupes"
  rm -f "$PIDF.dupes"
}

start_loop() {
  iv=$(cfg_num "${REFRESH_INTERVAL:-3600}" 3600 30)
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

# CCB_FAST=1：测试专用，跳过规则重建与日志轮转（只做进程启停）。
# 规则重建里动态域名解析占约 40s，快速回归要连跑两次开关测试，用它把单轮压到 20s 内。
if [ "$CCB_FAST" = 1 ]; then
  log "[fast] CCB_FAST=1，跳过规则重建（沿用现有规则）"
else
  apply_rules
  rot
  log "启动完成，规则已应用"
fi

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
# 按 cmdline 扫描本模块同名脚本的实例，只留 keep 指定的那一个。
# pid 文件被系统清理或丢失时，光看 pid 文件会漏掉仍在跑的孤儿（会变成双份采样/双份守护）。
kill_strays() {
  me=$1; keep=$2
  for d in /proc/[0-9]*; do
    p=${d#/proc/}
    [ "$p" = "$$" ] && continue
    [ -n "$keep" ] && [ "$p" = "$keep" ] && continue
    cat "$d/cmdline" 2>/dev/null | tr '\0' ' ' | grep -q -- "$MODDIR/$me" || continue
    log "清理多余实例 $me pid=$p"
    kill -9 "$p" 2>/dev/null
  done
}

detect_alive() {
  p=$(cat "$DPID" 2>/dev/null)
  [ -n "$p" ] || return 1
  kill -0 "$p" 2>/dev/null || return 1
  cat "/proc/$p/cmdline" 2>/dev/null | tr '\0' ' ' | grep -q 'detect\.sh' || return 1
  return 0
}

stop_detect() {
  p=$(cat "$DPID" 2>/dev/null)
  [ -n "$p" ] && kill -9 "$p" 2>/dev/null
  rm -f "$DPID"
  kill_strays detect.sh ""
}

if [ "$DETECT_ENABLE" = 1 ]; then
  if detect_alive; then
    kill_strays detect.sh "$(cat "$DPID")"
    log "侦察进程已在运行 pid=$(cat "$DPID")，跳过"
  else
    kill_strays detect.sh ""
    : > "$DPID"
    setsid sh "$MODDIR/detect.sh" >/dev/null 2>&1 &
    sleep 1
    log "侦察进程已启动 pid=$(cat "$DPID") 间隔=$(cfg_num "${DETECT_INTERVAL:-60}" 60 30)s"
  fi
else
  stop_detect
fi

# ---- 守护进程（v1.2.1）----
guard_alive() {
  p=$(cat "$GPID" 2>/dev/null)
  [ -n "$p" ] || return 1
  kill -0 "$p" 2>/dev/null || return 1
  cat "/proc/$p/cmdline" 2>/dev/null | tr '\0' ' ' | grep -q 'ccb-guard\.sh' || return 1
  return 0
}

if [ "${GUARD_ENABLE:-1}" = 1 ]; then
  if [ "$CCB_NO_LOOP" != 1 ]; then
    if guard_alive; then
      kill_strays ccb-guard.sh "$(cat "$GPID")"
      log "守护进程已在运行 pid=$(cat "$GPID")，跳过"
    else
      old=$(cat "$GPID" 2>/dev/null)
      [ -n "$old" ] && kill -9 "$old" 2>/dev/null
      kill_strays ccb-guard.sh ""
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

# ---- 音量键跳转（v1.4.3 起改为 action.sh 按需读键，不再常驻监听）----
# 老版本会在这里 setsid 一个 ccb-volkey.sh 常驻 getevent。现在不起了：
# 只有点「操作」按钮时才读一次按键，平时音量键不经过模块。
# 从旧版升级上来时，这里按 cmdline 把可能还在跑的旧监听连同它的 getevent 收掉。
p=$(cat "$VPID" 2>/dev/null)
[ -n "$p" ] && kill -9 "$p" 2>/dev/null
rm -f "$VPID"
for d in /proc/[0-9]*; do
  pp=${d#/proc/}
  [ "$pp" = "$$" ] && continue
  case "$(cat "$d/cmdline" 2>/dev/null | tr '\0' ' ')" in
    *ccb-volkey.sh*) kill -9 "$pp" 2>/dev/null ;;
  esac
done
rm -f /data/local/tmp/ccb-volkey.fifo
: > /dev/null 2>&1

# ---- WebUI 状态快照（v1.4.5）----
# 这台机的 KSU WebUI 宿主里 exec/spawn 叫得到但不回传结果、命令副作用也不落盘，
# 页面因此改成直读这份由 root 定时写好的快照，全程不经过 exec。
# 放在单次模式退出之前：热加载也要把这条快照循环补起来。
SNAPF=/data/local/tmp/ccb-snap.pid
if [ -d "$MODDIR/webroot" ]; then
  # v1.5.1：umask 只约束新建文件，历史上被 umask 000 放大成 666 的旧文件要就地自愈一次
  chmod 644 "$MODDIR/webroot/ccb-live.txt" 2>/dev/null
  chmod 644 "$SNAPF" 2>/dev/null
  chmod 644 "$CAND" 2>/dev/null
  chmod 644 /data/adb/ccb-newpkgs.tsv 2>/dev/null
  # v1.4.8：不再只信 pid 文件。热加载时旧循环还在、pid 文件可能被覆盖或失效，
  # 只靠 pid 校验会叠出第二条循环（实测出现过两条同时写同一个 tmp）。
  # 这里直接遍历 /proc 认领：留一条、多余的收掉，一条都没有才新建。
  snap_keep=""
  for d in /proc/[0-9]*; do
    snap_p=${d#/proc/}
    [ "$snap_p" = "$$" ] && continue
    snap_cl=$(cat "$d/cmdline" 2>/dev/null | tr '\0' ' ')
    case "$snap_cl" in
      *ccb-snap-loop*)
        if [ -z "$snap_keep" ]; then
          snap_keep=$snap_p
        else
          kill -9 "$snap_p" 2>/dev/null
          log "WebUI 快照循环重复 pid=$snap_p，已收掉"
        fi
        ;;
      *state.sh*ccb-live.tmp*|*ccb-live.tmp*state.sh*)
        kill -9 "$snap_p" 2>/dev/null
        log "WebUI 快照循环旧格式 pid=$snap_p，已换成新版"
        ;;
    esac
  done
  if [ -n "$snap_keep" ]; then
    [ "$(cat "$SNAPF" 2>/dev/null)" = "$snap_keep" ] || echo "$snap_keep" > "$SNAPF"
  else
    rm -f "$SNAPF"
    setsid sh -c "echo \$\$ > '$SNAPF'; while :; do sh '$MODDIR/webroot/state.sh' > '$MODDIR/webroot/ccb-live.tmp' 2>&1; cmp -s '$MODDIR/webroot/ccb-live.tmp' '$MODDIR/webroot/ccb-live.txt' || mv -f '$MODDIR/webroot/ccb-live.tmp' '$MODDIR/webroot/ccb-live.txt'; [ -f '$MODDIR/webroot/ccb-live.tmp' ] && rm -f '$MODDIR/webroot/ccb-live.tmp'; sleep 5; done # ccb-snap-loop" >/dev/null 2>&1 &
    sleep 1
    # v1.5.1：pid 由子进程自己写进 SNAPF，开机早期 ps 抓取会落空（日志出现 pid= 空白），
    # 改成轮询读 pid 文件，最多 3 次 × 1 秒，最后才退回 ps
    snap_new=
    snap_try=0
    while [ "$snap_try" -lt 3 ]; do
      snap_new=$(cat "$SNAPF" 2>/dev/null)
      [ -n "$snap_new" ] && [ -d "/proc/$snap_new" ] && break
      snap_new=
      snap_try=$((snap_try + 1))
      [ "$snap_try" -lt 3 ] && sleep 1
    done
    if [ -z "$snap_new" ]; then
      snap_new=$(ps -A -o PID,ARGS 2>/dev/null | grep '[c]cb-snap-loop' | awk 'NR==1{print $1}')
    fi
    [ -n "$snap_new" ] && echo "$snap_new" > "$SNAPF"
    log "WebUI 状态快照循环已启动 pid=${snap_new:-?}（5s）"
  fi
fi

# 单次模式（热加载/测试）在侦察与快照处理完后再退出
[ "$CCB_NO_LOOP" = 1 ] && exit 0
