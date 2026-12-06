#!/system/bin/sh
# v1.5.1：开机服务的 umask 是 000，重建出来的 ccb-live.txt / pid 会变成 666（任何应用可改），
# 统一收紧到 022，新建文件为 644
umask 022
# v1.2.12：xtables 锁被别的模块（如 AGH）占住时，单次 -w 5 等不到就重试一次
ipw() { c=$1; shift; "$c" -w 5 "$@" 2>/dev/null; rc=$?; if [ "$rc" = 4 ]; then sleep 1; "$c" -w 5 "$@" 2>/dev/null; rc=$?; fi; return $rc; }
# 确保 src 链里只有一条 "-j dst"，并把它放到位次 pos。
# pos=I 插到最前；ADG 排在 ADGUARD_OUT 之后（无该链则追加）；A 追加即可。
# 位次统一按「规则序号」：-S 首行是 -P 策略行，行号减 1 才是序号。
# 旧写法插入用 -S 行号、校验用「行号+1」，两套坐标不一致，ADG 模式下每轮都判位置错、
# 删了重插，规则表因此反复抖动。
jump_unique() {
  cmd=$1; src=$2; dst=$3; pos=${4:-A}
  i=0
  while [ "$("$cmd" -w 5 -S "$src" 2>/dev/null | grep -cxF -- "-A $src -j $dst")" -gt 1 ] && [ "$i" -lt 100 ]; do
    "$cmd" -w 5 -D "$src" -j "$dst" 2>/dev/null || return 1
    i=$((i + 1))
  done
  want=0
  case "$pos" in
    I) want=1 ;;
    ADG)
      ln=$("$cmd" -w 5 -S "$src" 2>/dev/null | grep -nxF -- "-A $src -j ADGUARD_OUT" | head -1 | cut -d: -f1)
      case "$ln" in ''|*[!0-9]*) want=0 ;; *) want=$ln ;; esac
      ;;
  esac
  cur=$("$cmd" -w 5 -S "$src" 2>/dev/null | grep -nxF -- "-A $src -j $dst" | head -1 | cut -d: -f1)
  case "$cur" in ''|*[!0-9]*) cur=0 ;; esac
  if [ "$cur" -gt 0 ]; then
    [ "$want" -eq 0 ] && return 0
    [ "$((cur - 1))" = "$want" ] && return 0
    "$cmd" -w 5 -D "$src" -j "$dst" 2>/dev/null || return 1
  fi
  if [ "$want" -gt 0 ]; then
    "$cmd" -w 5 -I "$src" "$want" -j "$dst" 2>/dev/null && return 0
  fi
  "$cmd" -w 5 -A "$src" -j "$dst" 2>/dev/null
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
V6ALARM=/data/adb/ccb-v6-alarm
UIDMISS=/data/adb/ccb-uid-miss
PKGMISS=/data/adb/ccb-pkg-miss
PKGRES=/data/adb/ccb-pkg-res
ALLOWU=/data/adb/ccb-allow-uids
ALLOWI=/data/adb/ccb-allow-ips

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

# 日志轮转：超限时不再把旧内容直接销毁，而是先把最近 LOG_MAX 字节归档到 $LOG.1（覆盖上一代），
# 当前日志再按 300 行 / 50 行 / 字节收敛。任何时刻最多两份、总量不超过 2×LOG_MAX，
# 但上一代历史完整可查——原先超限就直接 tail 掉，出问题回看只剩最后几十行。
rot() {
  [ -f "$LOG" ] || return 0
  max=$(cfg_num "${LOG_MAX:-131072}" 131072 4096)
  sz=$(wc -c < "$LOG" 2>/dev/null)
  [ -z "$sz" ] && return 0
  [ "$sz" -le "$max" ] 2>/dev/null && return 0
  tail -c "$max" "$LOG" > "$LOG.1.t" 2>/dev/null && mv -f "$LOG.1.t" "$LOG.1" 2>/dev/null
  chmod 644 "$LOG.1" 2>/dev/null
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
# v1.5.14：nslookup 遇到 CNAME 链（如 *.coloros.com → AWS 主机名）时可能吐回主机名而非 IP，
# 而 iptables -d <主机名> 会自己去解析，既白等又可能写入非预期地址。这里只放行合法 IPv4。
resolve() {
  h=$1
  if [ -x "$BBNS" ]; then
    r=$("$BBNS" nslookup "$h" 127.0.0.1 2>/dev/null | awk '/^Name:/{f=1} f && /^Address [0-9]+:/{print $NF}')
    [ -z "$r" ] && r=$("$BBNS" nslookup "$h" 2>/dev/null | awk '/^Name:/{f=1} f && /^Address [0-9]+:/{print $NF}')
    if [ -n "$r" ]; then
      r=$(echo "$r" | awk '/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/')
      [ -n "$r" ] && { echo "$r"; return 0; }
    fi
  fi
  r=$(ping -c 1 -W 2 "$h" 2>/dev/null | awk 'NR==1{gsub(/[()]/,"",$3); if ($3 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) print $3}')
  [ -n "$r" ] && { echo "$r"; return 0; }
  # v1.5.20：本地 DNS 被 dns-filter 等模块劫持后，nslookup/ping 都拿不到 A 记录，
  # 动态域名层会整体失效（实测 64 个域名只解析出个位数，全靠静态表兜底）。
  # 这里用 DoH 直取 A 记录补上；连续失败 5 次就放弃本轮，避免断网时每域名空等超时。
  [ "${IPV4_DOH:-1}" = 1 ] || return 0
  [ "${doh_fail:-0}" -ge 5 ] && return 0
  u="${IPV4_DOH_URL:-https://dns.alidns.com/resolve}?name=$h&type=A"
  if doh_get "$u"; then
    doh_fail=0
    grep -o '"type":1,"data":"[0-9.]*"' "$DOH" 2>/dev/null | sed 's/.*"data":"\(.*\)"/\1/' | awk '/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/'
    rm -f "$DOH"
  else
    doh_fail=$(( ${doh_fail:-0} + 1 ))
  fi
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
  [ "$IPV6_ENABLE" = 1 ] && [ "$IPV6_DOH" = 1 ] || return 0
  have6 || return 0
  [ "$v6_abort" = y ] && return 0
  if doh_get "${IPV6_DOH_URL:-https://dns.alidns.com/resolve}?name=$h&type=AAAA" \
     || doh_get "${IPV6_DOH_FALLBACK:-https://doh.pub/dns-query}?name=$h&type=AAAA"; then
    v6_chain=0
  else
    v6_chain=$((v6_chain + 1))
    if [ "$v6_chain" -ge "$V6_DOH_BREAK" ]; then
      v6_abort=y
      log "[v6] 连续 $v6_chain 个域名两家 DoH 都没回，本轮跳过剩余 AAAA 查询"
    fi
    return 0
  fi
  tr -d ' \n' < "$DOH" 2>/dev/null | grep -o '"type":28,"data":"[^"]*"' | cut -d'"' -f6
  rm -f "$DOH"
}

is_v4() { echo "$1" | grep -Eq '^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+/?[0-9]*$'; }
is_v6() { case "$1" in *:*) return 0 ;; *) return 1 ;; esac; }
# 除 ip6tables 可用外，还要求设备真有 v6 出口（存在默认路由）。
# 只分到 global 地址却没有默认路由时（运营商给了地址但不通），DoH 查 AAAA 必然全失败，
# 每轮都会记一条“DoH 全失败”，既做无意义请求又刷噪音告警。
# v1.5.24：Android 走策略路由，default 都在各网络表（wlan0 / rmnet_data*），主表为空。
# 旧写法只查主表，必然判成「没有 v6 出口」，整条 v6 拦截链不建规则，
# 走 IPv6 的云控服务全部漏网（实测华为应用市场即通过 2408:... 直连）。
# 改为逐表查 default，并排除 unreachable/prohibit/blackhole 与 dummy 接口。
have6() {
  command -v ip6tables >/dev/null 2>&1 || return 1
  ip -6 addr show 2>/dev/null | grep -q "inet6.*scope global" || return 1
  ip -6 route show table all 2>/dev/null | grep default \
    | grep -vE "unreachable|prohibit|blackhole|dev dummy" | grep -q .
}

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
  doh_fail=0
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
    v6ok=n
    [ "$IPV6_ENABLE" = 1 ] && [ "$IPV6_DOH" = 1 ] && have6 && v6ok=y
    v6_try=0; v6_chain=0; v6_abort=n
    # 不具备 DoH 条件时把告警复位为 na，避免历史 down/up 状态永久残留
    [ "$v6ok" = y ] || echo na > "$V6ALARM" 2>/dev/null
    for h in $DYNAMIC_DOMAINS; do
      for ip in $(resolve "$h"); do
        skip_ip "$ip" || echo "$ip" >> "$DYN_CUR"
      done
      if [ "$v6ok" = y ]; then
        v6_try=$((v6_try + 1))
        for ip in $(resolve6 "$h"); do
          skip_ip "$ip" || echo "$ip" >> "$DYN_CUR"
        done
      fi
    done
    # DoH 整体不可用的唯一判据是本轮触发了熔断：单域名查不到 AAAA 是常态（配置里的域名
    # 多数没有 AAAA 记录），不能据此告警，否则每轮都会误报 down。
    if [ "$v6_try" -gt 0 ]; then
      v6st=$(cat "$V6ALARM" 2>/dev/null)
      if [ "$v6_abort" = y ]; then
        if [ "$v6st" != down ]; then
          echo down > "$V6ALARM" 2>/dev/null; chmod 644 "$V6ALARM" 2>/dev/null
          log "[v6] DoH 整体不可用：连续 $v6_chain 个域名两家都没响应"
        fi
      elif [ "$v6st" = down ]; then
        echo up > "$V6ALARM" 2>/dev/null; chmod 644 "$V6ALARM" 2>/dev/null
        log "[v6] DoH 已恢复"
      fi
    fi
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
          # v1.5.15：历史缓存里可能混入 nslookup 的 PTR 主机名（如 ec2-*.amazonaws.com），
          # 直接透传会让 iptables -d 去解析域名并拖慢重建。这里只认 IPv4。
          case "$cip" in *[!0-9.]*|.*|*..*|*.) continue ;; esac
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

# 包名 → 当前 uid（v1.5.29）。
# 读 /data/system/packages.list（权威包表，root 可读，格式「包名 uid ...」），
# 不用 pm list packages -U：后者对 platform 共享 uid 的包会整条不列出。
pkg_uid() {
  awk -v p="$1" '$1 == p { print $2; exit }' /data/system/packages.list 2>/dev/null
}

# 按 uid 断网（v1.5.28 抽出函数，v1.5.29 增加包名来源）。
# 拦截名单 = BLOCK_UIDS（写死 uid）+ BLOCK_PKGS（包名，每次刷新重新解析当前 uid），合并去重后下发。
# 存在意义：uid 会随 App 重装、清数据、切换用户而变。只写 uid 时重装一次就变成「拦一个不存在的 uid」，
# 真身被完全放行——实测默认输入法重装后 uid 从 10381 变 10388，模块静默失效却看不出报错。
# 计数写全局 u / u6，供调用方记录。
apply_uid_rules() {
  u=0; u6=0
  v6on=n
  if [ "$IPV6_ENABLE" = 1 ] && have6; then v6on=y; fi

  # 汇总最终拦截名单。统一在前面补空格，便于用 " $id " 做存在性匹配
  _bu=" "
  for id in $BLOCK_UIDS; do
    case "$id" in ''|*[!0-9]*) continue ;; esac
    _bu="$_bu$id "
  done
  _pmiss=""
  _pres=""
  for p in $BLOCK_PKGS; do
    [ -z "$p" ] && continue
    _pu=$(pkg_uid "$p")
    case "$_pu" in
      ''|*[!0-9]*) _pmiss="$_pmiss $p"; continue ;;
    esac
    _bu="$_bu$_pu "
    _pres="$_pres$p=$_pu "
  done
  # 包名解析结果与失败清单，供 WebUI 与自检读取
  printf '%s\n' "$_pres" > /data/adb/ccb-pkg-res 2>/dev/null
  chmod 644 /data/adb/ccb-pkg-res 2>/dev/null
  _pprev=$(cat /data/adb/ccb-pkg-miss 2>/dev/null)
  if [ "$_pmiss" != "$_pprev" ]; then
    echo "$_pmiss" > /data/adb/ccb-pkg-miss 2>/dev/null
    chmod 644 /data/adb/ccb-pkg-miss 2>/dev/null
    [ -n "$_pmiss" ] && log "[pkg] 配置的包名$_pmiss 在本机包表里不存在，断网规则不会生效"
    [ -z "$_pmiss" ] && log "[pkg] 包名全部解析成功：$_pres"
  fi

  # 名单为空：摘跳转、清空并删链，避免上一版留下的规则继续断网
  if [ "$_bu" = " " ]; then
    ipw iptables -D $CO -j ccb_uid 2>/dev/null
    ipw iptables -F ccb_uid 2>/dev/null; ipw iptables -X ccb_uid 2>/dev/null
    ipw ip6tables -D $C6O -j ccb6_uid 2>/dev/null
    ipw ip6tables -F ccb6_uid 2>/dev/null; ipw ip6tables -X ccb6_uid 2>/dev/null
    return 0
  fi

  ipw iptables -n -L ccb_uid >/dev/null 2>&1 || ipw iptables -N ccb_uid 2>/dev/null
  jump_unique iptables $CO ccb_uid I
  ipw iptables -F ccb_uid 2>/dev/null
  if [ "$v6on" = y ]; then
    ipw ip6tables -n -L ccb6_uid >/dev/null 2>&1 || ipw ip6tables -N ccb6_uid 2>/dev/null
    jump_unique ip6tables $C6O ccb6_uid I
    ipw ip6tables -F ccb6_uid 2>/dev/null
  fi
  uidseen=" "
  for id in $_bu; do
    # uid 0 是 root/内核，永远不能拦（拦了 mihomo、模块自身、系统服务全断）；
    # 同一 uid 重复出现时只下发一次，避免规则冗余和计数漂移。
    [ "$id" = 0 ] && continue
    case "$uidseen" in *" $id "*) continue ;; esac
    uidseen="$uidseen$id "
    ipw iptables -A ccb_uid -m owner --uid-owner "$id" $JT && u=$((u+1))
    [ "$v6on" = y ] && ipw ip6tables -A ccb6_uid -m owner --uid-owner "$id" -j DROP 2>/dev/null && u6=$((u6+1))
  done
}

# 首屏快速防护（v1.5.28）：开机后 collect_ips 要串行解析 66 个域名的 A 与 AAAA 记录，
# 实测冷启动需要 90 秒左右才把规则灌进去，这段时间所有云控都在裸奔（实测 out=0 uid=0）。
# 这里先用「静态 IP + 追加名单 + 上一轮动态缓存」把等效防护在 1~2 秒内建起来，
# 随后 collect_ips 再完整解析并重建一次，两次之间只有毫秒级 flush 窗口。
quick_guard() {
  [ "${QUICK_GUARD:-1}" = 1 ] || return 0
  : > "$IPF.qg"
  for ip in $STATIC_IPS; do
    [ -z "$ip" ] && continue
    skip_ip "$ip" && continue
    echo "$ip" >> "$IPF.qg"
  done
  if [ -f "$EXTRA" ]; then
    while read -r ip; do
      [ -z "$ip" ] && continue
      skip_ip "$ip" && continue
      echo "$ip" >> "$IPF.qg"
    done < "$EXTRA"
  fi
  # 上一轮动态缓存（DYN 每行 ip 时间戳）：只取 v4，v6 靠下一轮完整解析补
  if [ -f "$DYN" ]; then
    while read -r cip cts; do
      [ -z "$cip" ] && continue
      case "$cip" in *[!0-9.]*|.*|*..*|*.) continue ;; esac
      skip_ip "$cip" && continue
      echo "$cip" >> "$IPF.qg"
    done < "$DYN"
  fi
  sort -u "$IPF.qg" > "$IPF.qg.u" 2>/dev/null && mv "$IPF.qg.u" "$IPF.qg"
  qn=$(wc -l < "$IPF.qg" 2>/dev/null); qn=${qn:-0}
  if [ "$qn" -eq 0 ]; then rm -f "$IPF.qg"; return 0; fi

  ipw iptables -F $CO 2>/dev/null
  ipw iptables -F $CI 2>/dev/null
  v6q=n
  if [ "$IPV6_ENABLE" = 1 ] && have6; then
    v6q=y
    ipw ip6tables -F $C6O 2>/dev/null
    ipw ip6tables -F $C6I 2>/dev/null
  fi
  ipw iptables -A $CI -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null
  [ "$v6q" = y ] && ipw ip6tables -A $C6I -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null
  while read -r ip; do
    [ -z "$ip" ] && continue
    ipw iptables -A $CO -d "$ip" $JT 2>/dev/null
    ipw iptables -A $CI -s "$ip" $JT 2>/dev/null
    if [ "$v6q" = y ]; then
      case "$ip" in
        *:*) ipw ip6tables -A $C6O -d "$ip" -j DROP 2>/dev/null
             ipw ip6tables -A $C6I -s "$ip" -j DROP 2>/dev/null ;;
      esac
    fi
  done < "$IPF.qg"
  apply_uid_rules
  log "[quick] 首屏防护已建：IP=$qn uid=${u:-0}/u6=${u6:-0}，随后进入完整解析"
  rm -f "$IPF.qg"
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
  quick_guard                   # 先用静态+缓存把防护顶上去，再做耗时解析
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

  # 入站：已建立连接的响应一律放行（被拦 uid 出站就被拒，建不了连接，不会借此漏网）
  ipw iptables -A $CI -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null
  v6on_now=n
  if [ "$IPV6_ENABLE" = 1 ] && have6; then
    v6on_now=y
    ipw ip6tables -A $C6I -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null
  fi

  v4=0; v6=0
  # 整包放行（v1.5.23）：按 uid 跳过全部 IP 拦截，必须排在 REJECT 之前
  # v1.5.24：v6 链同样要放行，否则 v6 拦截一旦真正生效，天气等业务会被连带断掉
  : > /data/adb/ccb-allow-uids 2>/dev/null
  aun=0
  for au in $ALLOW_UIDS; do
    case "$au" in ''|*[!0-9]*) continue ;; esac
    if ipw iptables -A $CO -m owner --uid-owner "$au" -j RETURN 2>/dev/null; then
      aun=$((aun+1))
      echo "$au" >> /data/adb/ccb-allow-uids
    fi
    [ "$v6on_now" = y ] && ipw ip6tables -A $C6O -m owner --uid-owner "$au" -j RETURN 2>/dev/null
  done
  [ "$aun" -gt 0 ] && chmod 644 /data/adb/ccb-allow-uids 2>/dev/null
  # 业务放行（v1.5.23）：uid+IP 白名单必须排在 IP 拦截之前，
  # 否则 REJECT 先命中，后面的放行规则永远轮不到（旧版把放行链挂在链尾，形同虚设）
  : > /data/adb/ccb-allow-ips 2>/dev/null
  an=0
  for kv in $ALLOW_UID_IPS; do
    case "$kv" in *:*) : ;; *) continue ;; esac
    au=${kv%%:*}; aip=${kv#*:}
    case "$au" in ''|*[!0-9]*) continue ;; esac
    is_v4 "$aip" || continue
    if ipw iptables -A $CO -m owner --uid-owner "$au" -d "$aip" -j RETURN 2>/dev/null; then
      an=$((an+1))
      grep -qxF "$aip" /data/adb/ccb-allow-ips 2>/dev/null || echo "$aip" >> /data/adb/ccb-allow-ips
    fi
  done
  [ "$an" -gt 0 ] && chmod 644 /data/adb/ccb-allow-ips 2>/dev/null
  while IFS= read -r ip; do
    [ -z "$ip" ] && continue
    if is_v4 "$ip"; then
      ipw iptables -A $CO -d "$ip" $JT 2>/dev/null && v4=$((v4+1))
      # 白名单 IP：入站只放行已建立连接的响应，主动入站仍按源 IP 丢弃
      grep -qxF "$ip" /data/adb/ccb-allow-ips 2>/dev/null && \
        ipw iptables -A $CI -s "$ip" -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null
      ipw iptables -A $CI -s "$ip" -j DROP 2>/dev/null
    elif is_v6 "$ip" && [ "$IPV6_ENABLE" = 1 ] && have6; then
      ipw ip6tables -A $C6O -d "$ip" -j DROP 2>/dev/null && v6=$((v6+1))
      ipw ip6tables -A $C6I -s "$ip" -j DROP 2>/dev/null
    fi
  done < "$IPF"

  apply_uid_rules
  # uid 存在性核对：配置里的 uid 是推断值，ColorOS 版本/机型不同可能对不上；对不上时规则
  # 照样建、但静默空转，所以查一次权威包表并在结果翻转时点名。
  # 读 /data/system/packages.list 而不是 pm list packages -U：后者对 platform 共享 uid 的包
  # （com.coloros.regservice / 10196 这类）根本不列出，每轮都误报「uid 缺失」把真问题盖掉。
  if [ -n "$(echo $BLOCK_UIDS)" ]; then
    ulist=$(awk '{print $2}' /data/system/packages.list 2>/dev/null | sort -u)
    if [ -n "$ulist" ]; then
      umiss=""
      for id in $BLOCK_UIDS; do
        case "$id" in ''|*[!0-9]*) continue ;; esac
        echo "$ulist" | grep -qx "$id" || umiss="$umiss $id"
      done
      if [ "$umiss" != "$(cat "$UIDMISS" 2>/dev/null)" ]; then
        echo "$umiss" > "$UIDMISS" 2>/dev/null; chmod 644 "$UIDMISS" 2>/dev/null
        [ -n "$umiss" ] && log "[uid] 配置的 uid$umiss 在本机包表里不存在，按 uid 断网是空转"
      fi
    fi
  fi

  # 侦察链：只计数不丢包（RETURN 回原链继续）。v1.5.23 起插到链首，
  # 旧版追加在链尾时，已被 REJECT 命中的包根本进不来，计数对拦截目标全漏
  if [ "$DETECT_ENABLE" = 1 ]; then
    ipw iptables -n -L ccb_detect >/dev/null 2>&1 || ipw iptables -N ccb_detect 2>/dev/null
    jump_unique iptables $CO ccb_detect I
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
  pb=0; [ -n "$(echo $BLOCK_PKGS)" ] && pb=1
  {
    echo "updated=$(date '+%F %T')"
    echo "v4_rules=$v4a"
    echo "v6_rules=$v6a"
    echo "pkg_block=$pb"
    echo "uid_rules=$u"
    echo "uid6_rules=$u6"
    echo "dyn_total=${dyn_total:-0}"
    echo "dyn_sticky=$sticky"
    echo "v6_dyn=$v6d"
    echo "detect=${DETECT_ENABLE:-0}"
  } > "$STAT"

  log "规则已刷新：v4=$v4a(本轮新增$v4) v6=$v6a(本轮新增$v6,v6源=$v6d) 包名=$pb(u=$u u6=$u6) 动态=${dyn_total:-0}(缓存$sticky)"
}

# 开机健康摘要：把这一轮的结论压成一条，异常直接点名。
# 原先开机后只有一句“启动完成，规则已应用”，规则其实没下发、跳转被子模块顶掉、
# DoH 整体失效、按 uid 的规则空转都看不出来，必须自己翻日志才能发现。
health_summary() {
  hs=0; hd=""
  if iptables -t filter -S >/dev/null 2>&1; then
    be=$(iptables --version 2>/dev/null | grep -oE "(nf_tables|legacy)" | head -1)
    [ -n "$be" ] || be=ok
  else
    be=unavailable; hs=$((hs+1)); hd="$hd iptables不可用"
  fi
  jo=$(iptables -S OUTPUT 2>/dev/null | grep -cxF -- "-A OUTPUT -j $CO"); jo=${jo:-0}
  ji=$(iptables -S INPUT 2>/dev/null | grep -cxF -- "-A INPUT -j $CI"); ji=${ji:-0}
  if [ "$jo" != 1 ] || [ "$ji" != 1 ]; then hs=$((hs+1)); hd="$hd 跳转$jo/$ji"; fi
  ro=$(iptables -S $CO 2>/dev/null | grep -cE -- "-j (DROP|REJECT)"); ro=${ro:-0}
  if [ "$ro" -lt 1 ] 2>/dev/null; then hs=$((hs+1)); hd="$hd 出站规则为0"; fi
  v6st=$(cat /data/adb/ccb-v6-alarm 2>/dev/null)
  if [ "$IPV6_ENABLE" = 1 ] && [ "$IPV6_DOH" = 1 ] && have6; then
    [ "$v6st" = down ] && { hs=$((hs+1)); hd="$hd DoH全失败"; }
  elif [ "$v6st" != na ]; then
    echo na > /data/adb/ccb-v6-alarm 2>/dev/null
  fi
  um=$(cat /data/adb/ccb-uid-miss 2>/dev/null)
  [ -n "$um" ] && { hs=$((hs+1)); hd="$hd uid缺失:$um"; }
  pm=$(cat /data/adb/ccb-pkg-miss 2>/dev/null)
  [ -n "$pm" ] && { hs=$((hs+1)); hd="$hd 包名缺失:$pm"; }
  if [ "$hs" -eq 0 ]; then
    log "[health] 自检通过：iptables=$be 出站=${ro} 跳转=${jo}/${ji} 按uid=${u:-0} v6=${v6a:-0} 动态=${dyn_total:-0}"
  else
    log "[health] 自检异常 ${hs} 项：$hd （iptables=$be 出站=${ro} 跳转=${jo}/${ji} 按uid=${u:-0} v6=${v6a:-0}）"
  fi
}

refresh_loop() {
  while :; do
    sleep "$(cfg_num "${REFRESH_INTERVAL:-3600}" 3600 30)"
    CCB_NO_LOOP=1 sh "$MODDIR/service.sh" >/dev/null 2>&1
    rot
  done
}

loop_pid() { cat "$PIDF" 2>/dev/null; }

# 常驻进程存活判定，四类（刷新循环 / 侦察 / 守护 / 快照）共用一套口径：
#   pid 文件有值 → pid>1 → 进程在 → cmdline 含标记 → 脚本不比进程旧（脚本被热加载替换就重启）
# 以前每个进程各写一遍，有的校 mtime、有的不校，热加载后常出现「新脚本 + 旧进程」长期并存。
daemon_alive() {
  dp=$(cat "$1" 2>/dev/null)
  case "$dp" in ''|*[!0-9]*) return 1 ;; esac
  [ "$dp" -gt 1 ] || return 1
  kill -0 "$dp" 2>/dev/null || return 1
  [ -n "$2" ] || return 0
  tr '\0' ' ' < "/proc/$dp/cmdline" 2>/dev/null | grep -q -- "$2" || return 1
  if [ -n "$3" ]; then
    fm=$(stat -c %Y "$3" 2>/dev/null)
    pm=$(stat -c %Y "/proc/$dp" 2>/dev/null)
    [ -n "$fm" ] && [ -n "$pm" ] && [ "$fm" -gt "$pm" ] 2>/dev/null && return 1
  fi
  return 0
}

loop_alive() { daemon_alive "$PIDF" 'service\.sh'; }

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

# 开机健康摘要：无论是否走了快速模式，都按当前实际状态自检一次
health_summary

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

detect_alive() { daemon_alive "$DPID" 'detect\.sh' "$MODDIR/detect.sh"; }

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
guard_alive() { daemon_alive "$GPID" 'ccb-guard\.sh' "$MODDIR/ccb-guard.sh"; }

if [ "${GUARD_ENABLE:-1}" = 1 ]; then
  if guard_alive; then
    [ "$CCB_NO_LOOP" = 1 ] || kill_strays ccb-guard.sh "$(cat "$GPID")"
    [ "$CCB_NO_LOOP" = 1 ] || log "守护进程已在运行 pid=$(cat "$GPID")，跳过"
  else
    # v1.5.17：CCB_NO_LOOP=1（热加载单次重建、刷新循环内调用）此前会连带跳过守护启动，
    # 导致热加载替换文件、旧 guard 被收掉后没人补位，模块失去自愈能力。
    # 单次模式下仍要保证守护存活，只是不做全局 kill_strays，避免误伤正在跑的同名进程。
    old=$(cat "$GPID" 2>/dev/null)
    [ -n "$old" ] && kill -9 "$old" 2>/dev/null
    [ "$CCB_NO_LOOP" = 1 ] || kill_strays ccb-guard.sh ""
    : > "$GPID"
    setsid sh "$MODDIR/ccb-guard.sh" >/dev/null 2>&1 &
    sleep 1
    log "守护进程已启动 pid=$(cat "$GPID") 间隔=${GUARD_INTERVAL:-60}s"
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
# 循环体内容指纹：build 阶段按 service.sh 全文算出后替换进来。循环体一改指纹就变，
# 认领时比对指纹，指纹不符的旧循环会被换掉——不靠人工记版本号，也不会漏
SNAPSIG=33b68889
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
        case "$snap_cl" in
          *"ccb-snap-loop-$SNAPSIG"*)
            if [ -z "$snap_keep" ]; then
              snap_keep=$snap_p
            else
              kill -9 "$snap_p" 2>/dev/null
              log "WebUI 快照循环重复 pid=$snap_p，已收掉"
            fi
            ;;
          *)
            # v1.5.6：循环体与本版不一致（内容指纹不同）就换成新版。
            # 原来只认 ccb-snap-loop 这个标记，导致改了循环体也永远换不掉旧进程
            kill -9 "$snap_p" 2>/dev/null
            log "WebUI 快照循环内容已过期 pid=$snap_p，已换成新版"
            ;;
        esac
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
    setsid sh -c "echo \$\$ > '$SNAPF'; while :; do sh '$MODDIR/webroot/state.sh' > '$MODDIR/webroot/ccb-live.tmp' 2>&1; cmp -s '$MODDIR/webroot/ccb-live.tmp' '$MODDIR/webroot/ccb-live.txt' || mv -f '$MODDIR/webroot/ccb-live.tmp' '$MODDIR/webroot/ccb-live.txt'; [ -f '$MODDIR/webroot/ccb-live.tmp' ] && rm -f '$MODDIR/webroot/ccb-live.tmp'; sleep 5; done # ccb-snap-loop-33b68889" >/dev/null 2>&1 &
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
    log "WebUI 状态快照循环已启动 pid=${snap_new:-?}（固定 5s）"
  fi
fi

# 单次模式（热加载/测试）在侦察与快照处理完后再退出
[ "$CCB_NO_LOOP" = 1 ] && exit 0
