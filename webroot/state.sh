MOD=/data/adb/modules/coloros-cloud-block
v=$(sed -n 's/^version=//p' "$MOD/module.prop" 2>/dev/null | head -n1)
c=$(sed -n 's/^versionCode=//p' "$MOD/module.prop" 2>/dev/null | head -n1)
alive() { p=$(cat "$1" 2>/dev/null); [ -n "$p" ] && kill -0 "$p" 2>/dev/null && echo "$p"; }
cnt() { echo "$1" | tr -d ' '; }
echo "VER=$v"
echo "CODE=$c"
echo "OUT=$(cnt "$(iptables -w 5 -S ccb_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')")"
echo "IN=$(cnt "$(iptables -w 5 -S ccb_in 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')")"
echo "V6=$(cnt "$(ip6tables -w 5 -S ccb6_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)')")"
echo "UIDR=$(cnt "$(iptables -w 5 -S ccb_uid 2>/dev/null | grep -c 'uid-owner')")"
echo "DYN=$(cnt "$(grep -c . /data/adb/ccb-dyn 2>/dev/null)")"
echo "LOOP=$(alive /data/local/tmp/ccb-refresh.pid)"
echo "DET=$(alive /data/local/tmp/ccb-detect.pid)"
echo "GRD=$(alive /data/local/tmp/ccb-sentinel.pid)"
echo "PROMO=$(cat /data/adb/ccb-promo 2>/dev/null)"
echo "KEYS=$(sed -n 's/^ST_KEYS=//p' "$MOD/config.conf" 2>/dev/null | head -n1)"
echo "UPD=$(sed -n 's/^updated=//p' /data/adb/ccb-status 2>/dev/null | head -n1)"
echo "LOG=$(cnt "$(wc -l < /data/adb/ccb.log 2>/dev/null)")"
