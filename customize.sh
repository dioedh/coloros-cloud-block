#!/system/bin/sh
# Magisk 安装阶段
v=$(grep -E "^version=" "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2)
ui_print "- 模块：ColorOS 远程风控机制研究 ${v:-unknown}"
set_perm_recursive $MODPATH 0 0 0755 0644
for f in service.sh uninstall.sh action.sh customize.sh detect.sh ccb-promote.sh ccb-guard.sh; do
  [ -f "$MODPATH/$f" ] && set_perm "$MODPATH/$f" 0 0 0755
done

# 升级时的配置处理：
# 1) 上次安装后 config 没被改过（md5 与记录一致）→ 直接用本版默认，旧块不会长期滞留；
# 2) 改过 → 保留旧值，只把本版「新增的配置项」整块补进去，旧文件备份为 config.conf.bak。
# 旧实现按 ^KEY= 逐行比对，多行引号值（STATIC_IPS="…"）只会补到首行，值和闭合引号全丢，
# 会生成 DETECT_SKIP_UIDS=" 这种残行，source 时整份配置解析失败。
CFG_OLD=/data/adb/modules/coloros-cloud-block/config.conf
CFG_NEW=$MODPATH/config.conf
SUM=/data/adb/coloros-cloud-block/config.md5

# 从文件 $1 抽取 key $2 的整块：单行 KEY=值，或从 KEY=" 一直取到闭合引号那一行
cfg_block() {
  awk -v k="$2" '
    index($0, k "=") == 1 {
      if ($0 ~ /="$/) {
        print
        while ((getline line) > 0) { print line; if (line ~ /"$/) break }
        exit
      }
      print; exit
    }
  ' "$1"
}

if [ -f "$CFG_OLD" ] && [ -s "$CFG_OLD" ] && [ -f "$CFG_NEW" ]; then
  old_sum=$(md5sum "$CFG_OLD" 2>/dev/null | awk '{print $1}')
  rec_sum=$(cat "$SUM" 2>/dev/null)
  if [ -n "$rec_sum" ] && [ -n "$old_sum" ] && [ "$old_sum" = "$rec_sum" ]; then
    ui_print "- config.conf 未被修改，已更新为本版默认值"
  else
    cp -f "$CFG_OLD" "$CFG_OLD.bak" 2>/dev/null
    cp -f "$CFG_OLD" "$CFG_NEW.tmp"
    for k in $(awk '/^[A-Za-z_][A-Za-z0-9_]*=/{k=$0; sub(/=.*/, "", k); print k}' "$CFG_NEW" | sort -u); do
      grep -qE "^[[:space:]]*$k=" "$CFG_NEW.tmp" 2>/dev/null && continue
      cfg_block "$CFG_NEW" "$k" >> "$CFG_NEW.tmp"
    done
    printf '\n' >> "$CFG_NEW.tmp"
    mv -f "$CFG_NEW.tmp" "$CFG_NEW"
    ui_print "- 已保留原有 config.conf，并整块补入本版新增配置项"
    ui_print "- 旧配置备份为 config.conf.bak；本版新增的拦截条目请对照包内默认值同步"
  fi
fi

chmod 0644 "$CFG_NEW" 2>/dev/null
mkdir -p /data/adb/coloros-cloud-block 2>/dev/null
md5sum "$CFG_NEW" 2>/dev/null | awk '{print $1}' > "$SUM" 2>/dev/null
chmod 0644 "$CFG_NEW" "$SUM" 2>/dev/null
ui_print "- 安装完成，重启生效；配置在 $MODPATH/config.conf"
ui_print "- 按 config.conf 拦截系统上报组件与上报网关，入口在面具「操作」按钮"
ui_print "- 在 Windows 编辑 config 存成 CRLF 也能正常读取"
