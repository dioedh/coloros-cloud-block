#!/system/bin/sh
# v1.2.12：xtables 锁被别的模块（如 AGH）占住时，单次 -w 5 等不到就重试一次
ipw() { c=$1; shift; "$c" -w 5 "$@" 2>/dev/null; rc=$?; if [ "$rc" = 4 ]; then sleep 1; "$c" -w 5 "$@" 2>/dev/null; rc=$?; fi; return $rc; }

# 把候选表里的 IP 写进追加名单并立即生效：sh ccb-promote.sh <IP> [IP...]
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block
EXTRA=/data/adb/coloros-cloud-block/extra
EXTRA_T=/data/adb/coloros-cloud-block/extra.ts
CAND=/data/adb/coloros-cloud-block/candidates.tsv
IPF=/data/adb/coloros-cloud-block/ips
LOG=/data/adb/coloros-cloud-block/log

[ $# -eq 0 ] && { echo "用法: sh ccb-promote.sh <IP> [IP...]"; exit 1; }

now=$(date +%s)
n=0
for ip in "$@"; do
  echo "$ip" | grep -Eq '^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+$' || { echo "跳过非 IPv4: $ip"; continue; }
  grep -qxF "$ip" "$EXTRA" 2>/dev/null && { echo "已在名单: $ip"; continue; }
  echo "$ip" >> "$EXTRA"
  [ -f "$EXTRA_T" ] || : > "$EXTRA_T"
  awk -v i="$ip" -v t="$now" '$1 != i {print} END {print i, t}' "$EXTRA_T" > "$EXTRA_T.n" 2>/dev/null     && mv "$EXTRA_T.n" "$EXTRA_T" 2>/dev/null
  n=$((n+1))
  echo "已加入: $ip"
done

[ "$n" -eq 0 ] && { echo "没有新增，未改动规则"; exit 1; }

CCB_NO_LOOP=1 sh "$MODDIR/service.sh" >/dev/null 2>&1
# 逐个确认每个新增 IP 都真的进了链（不能只看循环里最后一个 $ip）
for vip in "$@"; do
  echo "$vip" | grep -Eq '^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+$' || continue
  if iptables -S ccb_out 2>/dev/null | grep -q -- "-d $vip/32 "; then
    echo "规则已生效: $vip"
  else
    echo "未进链: $vip（可能被 skip_ip 过滤，如私网/回环）"
  fi
done
echo "追加名单: $(tr '\n' ' ' < "$EXTRA")"
echo "出站拦截数: $(ipw iptables -S ccb_out | grep -cE -- '-j (DROP|REJECT)')"
echo "$(date '+%F %T') [promote] 新增 $n 条: $*" >> "$LOG"
