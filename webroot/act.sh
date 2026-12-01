MOD=/data/adb/modules/coloros-cloud-block
# 页面用 `echo <b64> | base64 -d | CCB_ACT=xx sh -s` 调用，
# 这种写法下位置参数 $1/$2 取不到（sh -s 把后面的词当 $0），所以走环境变量
A=${CCB_ACT:-$1}
B=${CCB_ARG:-$2}
case "$A" in
  rebuild)
    sh "$MOD/service.sh" >/dev/null 2>&1
    echo "已重建规则"
    echo "出站: $(iptables -w 5 -S ccb_out 2>/dev/null | grep -cE -- '-j (DROP|REJECT)') 条"
    ;;
  promo)
    sh "$MOD/action.sh" promo "$B" 2>&1 | head -n2
    ;;
  log)
    tail -n 15 /data/adb/ccb.log 2>/dev/null
    ;;
  *)
    echo "未知动作: $A"
    ;;
esac
