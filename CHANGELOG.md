# 更新记录

## v1.2.2（2026-11-29）

- 新增「新包首次联网」：`detect.sh` 每轮用 `pm list packages -U` 重建包表并保留上一轮（`/data/adb/ccb-pkgmap.prev`），两轮比对出新出现的包，写进 `/data/adb/ccb-newpkgs.tsv`（uid、包名、发现时间、首次联网时间、首个目标 IP:端口/协议）。
- 新包 uid 临时并进监视名单，观察 `NEWPKG_DAYS`（默认 7）天；首个对外连接记 `[newpkg] 首次联网`，目标同时进候选表；超过窗口自动清掉。
- `config.conf` 新增第 9 节：`NEWPKG_ENABLE` / `NEWPKG_DAYS`。
- `action.sh` 增加「新包首次联网」区块（观察条数 + 最近 5 条）。
- 修正：`detect.sh` 在单次模式（自检/手动采样）也写 pid 文件，会把常驻侦察进程的 pid 覆盖成已退出的 pid，`service.sh` 误判后又起一个，出现两个侦察进程抢同一批状态文件；现在单次模式不写 pid，热加载脚本也会先清掉多余侦察进程。
- 修正：`action.sh` 新包区块里 awk `printf` 的换行写成裸换行，手机端 awk 会报语法错误；改为 `\n` 转义。
- 测试：新增 2 项探针断言（新包写入观察表、日志有 `[newpkg]`）与 1 项侦察恢复断言，全量断言 24 → 27 项。
- 文档：`docs/ENDPOINTS.md` 纳入构建——`build_ccb.py` 的 `ENDPOINTS` 常量是唯一正文，仓库 `build.py` 文件清单同步加入该条目，包内也带一份；README 目录说明 config 已扩到 9 节，并补上 `GUARD_ENABLE`、`NEWPKG_ENABLE` 等开关的位置。端点清单补记表外两条静态 IP（`111.206.30.166/167`）的来源：来自旧（symp）清单同段，未反查到域名，非域名级证据。
- 文档：`CHANGELOG.md` 也纳入构建（`build_ccb.py` 的 `CHANGELOG` 常量），发版时与 README、端点清单一起从构建源生成。

## v1.2.1（2026-11-29）

- 新增 `ccb-guard.sh` 守护：每 `GUARD_INTERVAL`（默认 300）秒检查 `ccb_out`/`ccb_in` 链与 OUTPUT/INPUT 跳转、刷新循环、侦察进程；连续 `GUARD_FAILS`（默认 2）次异常才调用 `service.sh` 重建，不重启手机。
- 进程存活判定读 `/proc/<pid>/cmdline` 比对脚本名，避免 pid 复用误判；模块目录消失或 `GUARD_ENABLE=0` 时自行退出。
- `config.conf` 新增第 8 节：`GUARD_ENABLE` / `GUARD_INTERVAL` / `GUARD_FAILS`。
- `service.sh` 启动守护；`uninstall.sh` 停守护并清理；`action.sh` 显示守护状态。
- 测试：断言从写死条数改成「相对本次基线」（动态 DNS 粘性缓存会让条数增长，旧断言会误报），并新增 6 项守护专项，合计 24 项。

## v1.2.0（2026-11-28）

- 新增上传目标侦察（`detect.sh`）：按间隔采样 socket 表，把监视 uid 连到的新地址记进 `/data/adb/ccb-candidates.tsv`，并用只计数不丢包的 `ccb_detect` 链量上传字节；只观察，不自动封。
- 新增 `ccb-promote.sh`：把确认过的候选 IP 写进 `/data/adb/ccb-extra` 并立即重建规则，`ccb_out` 追加拦截。
- `config.conf` 新增第 7 节：`DETECT_ENABLE` / `DETECT_INTERVAL` / `DETECT_MAX` / `DETECT_TTL_DAYS` / `DETECT_UIDS` / `DETECT_PKGS`。
- `action.sh` 增加候选列表与侦察进程状态；`uninstall.sh` 增加停侦察进程、删 `ccb_detect` 链、清候选与缓存文件。
- 修正：`CCB_NO_LOOP=1` 原先在侦察段之前退出，导致热加载后 `detect=1` 但进程没起来；现在单次模式也会启停侦察。
- 修正：手机端 toybox awk 对同一行多个 `"|"` 拼接会报 `non-terminated string`，改为 `sep` 变量与 `OFS` 拼接，候选的字节与命中计数恢复正常更新。
- 修正：包名映射去掉 `pm list packages -U` 输出里的 `package:` 前缀。

## v1.1.0（2026-11-28）

- 合并原「ColorOS 上报阻断模块」（`coloros-report-block`）：一份模块同时管云控下发与统计上报，不再需要单独安装上报模块。
- 新增第 3 节 `BLOCK_UIDS`：按 uid 直接丢弃出站流量（含 DNS），默认 `10102`（`com.oplus.statistics.rom`，DCS 统计采集）。实现为 `ccb_uid` 链，插在 `ccb_out` 第 1 位，先断 uid 再按 IP 兜。
- 静态表 21 → 23 条，补上报网关 `61.241.148.1`（DCS 449/443 上报出口）与兜底 `111.206.136.5`。
- `uninstall.sh` 同时清理 `ccb_uid` 链与跳转，无需重启即可放行。
- 修正 `customize.sh` 刷入提示里的版本号（原写死 v1.0.2）。

## v1.0.4（2026-11-28）

- 静态表加入实测到的第二组 CDN 池 `106.38.225.131/134/164/165/166`，静态条数 16 → 21。
- 原因：`obus` 在 `111.206.29.x` 与 `106.38.225.x` 之间轮换，动态解析只能抓到当下那一组，另一组会整段漏拦。

## v1.0.3

- 域名解析改用 Magisk busybox 的 `nslookup`，一次取回一个域名的全部 A/AAAA 记录。
- 原先用 `ping` 只能拿到一条 A 记录，同域名的其余 4～5 个地址照样能连通。

## v1.0.2

- 刷新循环每次都重新读 `config.conf`，改配置后不再需要重启循环。
- 修正 CRLF 配置读取：文件转 LF 后再 source，避免整份配置带 `\r` 导致规则全丢。
- 刷新循环改为 `setsid` 分离，并加 pid 身份校验与重复循环清理。

## v1.0.1

- 静态表补上 `111.206.29.131`（初版漏了这一条，导致主通道仍可连）。

## v1.0.0

- 初版：自建 `ccb_out` / `ccb_in` 链，16 条静态 IP + 10 个动态域名，可选 v6 与整包断网。
