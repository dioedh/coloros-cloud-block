#!/system/bin/sh
# 功能验收（模块基线协议）：每行输出 名称|OK|说明 或 名称|FAIL|说明，退出码 0 表示全部通过。
# 由 tools/verify.ps1 推送到 /data/local/tmp 执行，执行环境已注入 MODDIR / MODPATH / MODID。
# 只做只读判断与一次临时文件探测，不改规则、不重启任何东西。
#
# 结果行必须写成字面「名称|OK|」「名称|FAIL|」：check.ps1 是静态扫源码核对
# features.md 里标 verify 的功能有没有对应验收项，名称藏在函数参数里就扫不到。

M=${MODDIR:-/data/adb/modules/coloros-cloud-block}
D=/data/adb/coloros-cloud-block
CF=/data/adb/coloros-cloud-block/verify.cfg
FAILS=0

ok()  { echo "$1"; }
bad() { echo "$1"; FAILS=$((FAILS + 1)); }

# 进程探活：成功返回 0，失败返回 1，AP 为 pid、AM 为原因，供结果行直接引用
AP=""; AM=""
alive() {
  AP=$(cat "$1" 2>/dev/null)
  case "$AP" in
    ''|*[!0-9]*) AP=""; AM="pid 文件缺失或内容无效（$1）"; return 1 ;;
  esac
  if kill -0 "$AP" 2>/dev/null && tr '\0' ' ' < "/proc/$AP/cmdline" 2>/dev/null | grep -q "$2"; then
    AM="运行中 pid=$AP"; return 0
  fi
  AM="pid=$AP 不在或 cmdline 不含 $2"; return 1
}

mkdir -p "$D" 2>/dev/null
# 配置按 LF 读入：CRLF 会让变量值带尾随 \r，数值比较与字符串比较全部失真
if [ -f "$M/config.conf" ]; then
  tr -d '\r' < "$M/config.conf" > "$CF" 2>/dev/null
  if [ -s "$CF" ]; then . "$CF"; else . "$M/config.conf"; fi
fi

# 1) 核心文件
miss=""
for f in service.sh detect.sh action.sh ccb-guard.sh ccb-promote.sh uninstall.sh config.conf module.prop; do
  [ -f "$M/$f" ] || miss="$miss $f"
done
if [ -z "$miss" ]; then
  ok '模块文件|OK|8 个核心文件齐备'
else
  bad "模块文件|FAIL|缺失:$miss"
fi

# 2) 链本体
if iptables -S ccb_out >/dev/null 2>&1; then
  ok '出站链|OK|ccb_out 已建立'
else
  bad '出站链|FAIL|ccb_out 缺失'
fi
if iptables -S ccb_in >/dev/null 2>&1; then
  ok '入站链|OK|ccb_in 已建立'
else
  bad '入站链|FAIL|ccb_in 缺失'
fi

# 3) 跳转必须存在且唯一（重复跳转会让同一包被拦两次、计数翻倍）
jo=$(iptables -S OUTPUT 2>/dev/null | grep -cxF -- "-A OUTPUT -j ccb_out")
ji=$(iptables -S INPUT 2>/dev/null | grep -cxF -- "-A INPUT -j ccb_in")
if [ "${jo:-0}" = 1 ]; then
  ok '出站跳转|OK|OUTPUT 唯一 1 条'
else
  bad "出站跳转|FAIL|OUTPUT 跳转 ${jo:-0} 条，应为 1"
fi
if [ "${ji:-0}" = 1 ]; then
  ok '入站跳转|OK|INPUT 唯一 1 条'
else
  bad "入站跳转|FAIL|INPUT 跳转 ${ji:-0} 条，应为 1"
fi

# 4) 静态名单抽样：必须真的按 IP 进了 ccb_out（只数总数会被 uid 规则和白名单混进来）
# 普通 IP 抽 3 条、网段抽 1 条：网段规则是 "-d x.x.x.0/24"，拼 /32 会永远匹配不上。
# 模块每轮刷新会先清链再逐条重灌，抽样可能正好落在窗口期，因此最多重试 3 次再判定。
n=0; hit=0; nc=0; hc=0; sample=""
static_probe() {
  n=0; hit=0; nc=0; hc=0; sample=""
  for ip in $STATIC_IPS; do
    [ -z "$ip" ] && continue
    case "$ip" in
      */*)
        [ "$nc" -ge 1 ] && continue
        nc=$((nc + 1)); sample="$sample $ip"
        iptables -S ccb_out 2>/dev/null | grep -q -- "-d $ip " && hc=$((hc + 1))
        ;;
      *)
        [ "$n" -ge 3 ] && continue
        n=$((n + 1)); sample="$sample $ip"
        iptables -S ccb_out 2>/dev/null | grep -q -- "-d $ip/32 " && hit=$((hit + 1))
        ;;
    esac
  done
  return 0
}
stry=0
static_probe
while [ $((hit + hc)) -lt $((n + nc)) ] && [ "$stry" -lt 3 ]; do
  stry=$((stry + 1)); sleep 2; static_probe
done
if [ $((n + nc)) -eq 0 ]; then
  bad '静态拦截|FAIL|STATIC_IPS 为空，开机后没有任何静态防护'
elif [ $((hit + hc)) -eq $((n + nc)) ]; then
  ok "静态拦截|OK|抽样 $((n + nc)) 条全部进链（网段 $nc 条）"
else
  bad "静态拦截|FAIL|抽样 $((n + nc)) 条仅 $((hit + hc)) 条进链（$sample）"
fi

# 5) 按 uid 拦截抽样
n=0; hit=0
for u in $BLOCK_UIDS; do
  case "$u" in ''|*[!0-9]*) continue ;; esac
  [ "$n" -ge 2 ] && break
  n=$((n + 1))
  iptables -S ccb_uid 2>/dev/null | grep -q -- "--uid-owner $u " && hit=$((hit + 1))
done
if [ "$n" -eq 0 ]; then
  bad '按uid拦截|FAIL|BLOCK_UIDS 为空'
elif [ "$hit" -eq "$n" ]; then
  ok "按uid拦截|OK|抽样 $n 个 uid 全部进 ccb_uid"
else
  bad "按uid拦截|FAIL|抽样 $n 个 uid 仅 $hit 个进链"
fi

# 6) 安全断言：uid 0 永远不能被拦（拦了 root/内核/模块自身全断）
if iptables -S ccb_uid 2>/dev/null | grep -q -- '--uid-owner 0 '; then
  bad 'uid安全|FAIL|ccb_uid 出现 uid 0，root/内核会被断网'
else
  ok 'uid安全|OK|未拦 uid 0'
fi

# 7) 白名单位次：整包放行的 RETURN 必须排在首条 REJECT 之前，否则形同虚设
aw=$(echo $ALLOW_UIDS | awk '{print $1}')
if [ -z "$aw" ]; then
  ok '白名单位次|OK|ALLOW_UIDS 为空，跳过'
else
  lr=$(iptables -S ccb_out 2>/dev/null | grep -n -- "--uid-owner $aw .*-j RETURN" | head -1 | cut -d: -f1)
  lj=$(iptables -S ccb_out 2>/dev/null | grep -nE -- '-j (DROP|REJECT)' | head -1 | cut -d: -f1)
  case "$lr" in
    ''|*[!0-9]*) bad "白名单位次|FAIL|ALLOW_UIDS 首项 $aw 没有 RETURN 规则" ;;
    *)
      if [ -z "$lj" ]; then
        ok "白名单位次|OK|$aw 的 RETURN 在（当前无拦截规则）"
      elif [ "$lr" -lt "$lj" ]; then
        ok "白名单位次|OK|$aw RETURN(行$lr) 在首条 REJECT(行$lj) 之前"
      else
        bad "白名单位次|FAIL|$aw RETURN(行$lr) 排在 REJECT(行$lj) 之后，放行失效"
      fi
      ;;
  esac
fi

# 8) 侦察链：开启时必须唯一挂在 ccb_out 上（挂链尾会被 REJECT 挡住，采样全漏）
if [ "${DETECT_ENABLE:-0}" = 1 ]; then
  dc=$(iptables -S ccb_out 2>/dev/null | grep -cxF -- "-A ccb_out -j ccb_detect")
  if [ "${dc:-0}" = 1 ]; then
    ok '侦察链|OK|ccb_detect 唯一挂载'
  else
    bad "侦察链|FAIL|ccb_detect 挂载 ${dc:-0} 条，应为 1"
  fi
else
  ok '侦察链|OK|DETECT_ENABLE=0，跳过'
fi

# 9) 常驻进程
if [ "${DYNAMIC_ENABLE:-1}" = 1 ]; then
  if alive /data/local/tmp/ccb-refresh.pid 'service\.sh'; then
    ok "刷新循环|OK|$AM"
  else
    bad "刷新循环|FAIL|$AM"
  fi
else
  ok '刷新循环|OK|DYNAMIC_ENABLE=0，不要求'
fi
if [ "${DETECT_ENABLE:-1}" = 1 ]; then
  if alive /data/local/tmp/ccb-detect.pid 'detect\.sh'; then
    ok "侦察进程|OK|$AM"
  else
    bad "侦察进程|FAIL|$AM"
  fi
else
  ok '侦察进程|OK|DETECT_ENABLE=0，不要求'
fi
if [ "${GUARD_ENABLE:-1}" = 1 ]; then
  if alive /data/local/tmp/ccb-sentinel.pid 'ccb-guard\.sh'; then
    ok "守护进程|OK|$AM"
  else
    bad "守护进程|FAIL|$AM"
  fi
else
  ok '守护进程|OK|GUARD_ENABLE=0，不要求'
fi

# 10) 状态文件新鲜度：超过一个刷新周期 + 15 分钟没更新，说明重建停了
upd=$(sed -n 's/^updated=//p' "$D/status" 2>/dev/null | head -1)
if [ -z "$upd" ]; then
  bad '状态文件|FAIL|status 缺失或无 updated 字段'
else
  ts=$(date -d "$upd" +%s 2>/dev/null)
  case "$ts" in
    ''|*[!0-9]*) ok "状态文件|OK|updated=$upd（设备 date 不支持 -d，跳过时差）" ;;
    *)
      now=$(date +%s)
      iv=${REFRESH_INTERVAL:-3600}
      case "$iv" in ''|*[!0-9]*) iv=3600 ;; esac
      lim=$((iv + 900))
      age=$((now - ts))
      if [ "$age" -le "$lim" ]; then
        ok "状态文件|OK|updated=$upd，距今 ${age}s"
      else
        bad "状态文件|FAIL|updated=$upd，距今 ${age}s 超过 ${lim}s"
      fi
      ;;
  esac
fi

# 11) 数据目录可写（规则重建、候选表、日志都落在里面）
if [ -d "$D" ] && touch "$D/.verify.probe" 2>/dev/null; then
  rm -f "$D/.verify.probe"
  ok "数据目录|OK|$D 可写"
else
  bad "数据目录|FAIL|$D 不可写"
fi

# 12) 配置语法（source 前的最后一道闸）
if [ ! -s "$CF" ]; then
  bad '配置语法|FAIL|没有可解析的 config.conf'
elif sh -n "$CF" 2>/dev/null; then
  ok '配置语法|OK|config.conf 语法通过'
else
  bad '配置语法|FAIL|config.conf 语法错误，服务会读到半截配置'
fi

[ "$FAILS" -eq 0 ] && exit 0
exit 1
