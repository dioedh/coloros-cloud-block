#!/system/bin/sh
# 把候选表里的 IP 写进追加名单并立即生效：sh ccb-promote.sh <IP> [IP...]
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/coloros-cloud-block
EXTRA=/data/adb/ccb-extra
CAND=/data/adb/ccb-candidates.tsv
IPF=/data/adb/ccb-ips
LOG=/data/adb/ccb.log

[ $# -eq 0 ] && { echo "用法: sh ccb-promote.sh <IP> [IP...]"; exit 1; }

n=0
for ip in "$@"; do
  echo "$ip" | grep -Eq '^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+$' || { echo "跳过非 IPv4: $ip"; continue; }
  grep -qxF "$ip" "$EXTRA" 2>/dev/null && { echo "已在名单: $ip"; continue; }
  echo "$ip" >> "$EXTRA"
  n=$((n+1))
  echo "已加入: $ip"
done

[ "$n" -eq 0 ] && { echo "没有新增，未改动规则"; exit 1; }

CCB_NO_LOOP=1 sh "$MODDIR/service.sh" >/dev/null 2>&1
iptables -S ccb_out 2>/dev/null | grep -qF -- "-d $ip" && echo "规则已生效: $ip" || echo "请检查 ccb_out（$ip 可能被 skip_ip 过滤）"
echo "追加名单: $(tr '\n' ' ' < "$EXTRA")"
echo "出站规则数: $(iptables -S ccb_out | grep -c DROP)"
echo "$(date '+%F %T') [promote] 新增 $n 条: $*" >> "$LOG"
