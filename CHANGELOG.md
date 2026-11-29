# 更新记录

## v1.2.8（2026-11-29）

- 新增追加名单过期自清：`DETECT_PROMOTE_TTL_DAYS`（默认 30，写 0 = 永不过期）天内没有任何流量命中的已晋升 IP，下一次刷新时自动移出 `/data/adb/ccb-extra` 并删掉它的出站/入站规则，日志记 `[extra] 过期移除 <IP>`。这样自动晋升变成闭环：达到阈值进名单，长期不活动自动出名单，不会只增不减。
- 时间戳文件 `/data/adb/ccb-extra.ts`，由侦察每轮把「本轮仍在往外连」的地址推到当前时间；自动晋升和手动 `ccb-promote.sh` 写入时都会建/更新时间戳；没有时间戳的历史条目按「现在」起算，给一轮宽限。
- 裁剪发生在刷新重建规则之前（`collect_ips` 里先 `prune_extra`），因此到期的 IP 当轮就不会再进 `ccb_out` / `ccb_in`。
- 卸载脚本清理新增 `/data/adb/ccb-extra.ts` 及其中间文件。
- 文档：`README` 侦察章节补「过期自清」条目，撤销误封的说明改为「手动清两处，或让保鲜期自动处理」。

## v1.2.7（2026-11-29）

- 新增自动晋升（`DETECT_AUTOPROMOTE`，默认开）：候选表里命中次数 ≥ `DETECT_PROMOTE_HITS`（默认 3）且累计上传 ≥ `DETECT_PROMOTE_BYTES`（默认 65536）的地址，自动写进 `/data/adb/ccb-extra` 并重建一次规则，日志打 `[auto] 自动晋升 <IP>`，不用再手动跑 `ccb-promote.sh`。
- 限流与自保：每轮最多晋升 `DETECT_PROMOTE_MAX`（默认 5）个；追加名单封顶 200 条，到了就暂停晋升并记日志；晋升前仍过 `skip_ip`（私网/回环/链路本地一律不进）；已在本轮黑名单（`ccb-ips`）里的地址不重复加。
- 阈值与开关都写在 `config.conf` 第 7 节，三个数值项走 `cfg_num` 兜底（非数字按默认、低于下限按下限）；`DETECT_AUTOPROMOTE=0` 退回纯观察模式，行为与 v1.2.6 一致。
- 卸载脚本清理新增临时文件 `/data/adb/ccb-promote.tmp`。
- 文档：`README` 侦察章节改为「观察 + 晋升」两段，补阈值含义与撤销办法（从 `ccb-extra` 删 IP 后跑 `service.sh`）。

## v1.2.6（2026-11-29）

- 修正：侦察/守护进程的“是否已在跑”判断只看 pid 文件（`/data/local/tmp/ccb-detect.pid`、`ccb-sentinel.pid`）。pid 文件被系统清理或手动删掉后，`service.sh` 会再起一个实例，旧进程变成孤儿继续跑——实测删掉 pid 文件后出现 2 个侦察 + 2 个守护，采样和守护都变双份。
- 修法：新增 `kill_strays()`，按 `/proc/<pid>/cmdline` 匹配本模块脚本路径，只保留 pid 文件登记（或即将启动）的那个；侦察开启/关闭、守护开启/关闭四条路径都调用。
- 卸载脚本也加了同样的兜底扫描，排除自身 pid，避免模块卸载后还有进程循环重建规则。
- 修正：`build_ccb.py` 里那两处 `tr` 命令的转义被 Python 解释成了真正的 NUL 字节，产出的 `service.sh` / `uninstall.sh` 里嵌了 NUL；现在改为按字面量输出反斜杠加 0。功能上两种都能跑通，但文本里嵌 NUL 不算合法 shell 源码，GitHub 与 diff 工具都会把它当二进制看。
- 测试：`ccb-fulltest.sh` 新增第 29、30 项断言（断言总数 28 → 30）：先手动多起一个侦察进程确认出现双实例，再删掉 pid 文件，确认 `service.sh` 能收掉孤儿、只剩单实例。

## v1.2.5（2026-11-29）

- 修正：`REFRESH_INTERVAL` 没有数值校验，填 0 时刷新循环变成忙循环——实测 3 秒写出 11 行日志，等于每秒重新解析一次域名并重建一次规则。现在走 `cfg_num` 兜底：非数字按 3600、最小 30 秒。
- 修正：`DETECT_INTERVAL` 同样没有校验，填 0 时侦察进程常驻采样——实测 3 秒 CPU tick 增量 19（约 6% 单核）。现在最小 30 秒。
- 修正：`DETECT_MAX` 非数字时 `[ -lt ]` 报错走 false，候选计数规则静默失效；`LOG_MAX` 非数字时比较报错，日志被异常频繁裁剪。两者都加了兜底（最小 1 / 最小 4096）。
- 修正：`ccb-promote.sh` 末尾还在用 `grep -c DROP` 统计，REJECT 之后会打印「出站规则数: 0」；改成 `DROP|REJECT` 并把标签改为“出站拦截数”。
- 修正：`ccb-promote.sh` 多 IP 场景只用循环里最后一个 `$ip` 做「规则已生效」校验，前面的 IP 不确认；现在逐个校验，且用 `-d <ip>/32 ` 精确匹配（避免 `1.1.1.12` 被 `1.1.1.1` 误判）。
- 修正：入站链 `ccb_in` 恢复为 `DROP`。REJECT 会给对端回 ICMP port unreachable，等于暴露“设备在且端口是关的”，比静默丢弃更容易被识别；只让出站用 REJECT。
- 测试：当时 28 项断言不变，全部通过；另用一次性探针验证了间隔为 0 时的行为。

## v1.2.4（2026-11-29）

- 终止动作从 `DROP` 改为 `REJECT --reject-with icmp-port-unreachable`，新增配置项 `REJECT_ENABLE`（默认 1，改 0 回到旧行为）。
- 原因：`DROP` 在对端表现为超时，应用（手机管家、DCS 采集）会持续重连并耗电。实测 `curl` 到被拦网关要等 3.0 秒才失败。
- 实测（设备本机 OUTPUT 链临时探针，同一目标）：`DROP` 3.002 秒；`-p tcp -j REJECT --reject-with tcp-reset` 3.006 秒（没有改善，且不加 `-p tcp` 时内核直接报 `Invalid argument`）；`-j REJECT --reject-with icmp-port-unreachable` 0.001 秒。因此放弃 tcp-reset，统一用 icmp-port-unreachable，同时覆盖 UDP，不需要拆成两条规则。
- 覆盖范围：静态表、动态表、追加名单、按 uid 断网四条路径统一走这个动作；IPv6 链仍用 `DROP`（当前无 v6 记录，避免 ip6tables 拒绝类型差异）。
- 测试：`ccb-fulltest.sh` 的 `drops()` 改为统计 `DROP|REJECT`，断言数与逻辑不变（28 项）。

## v1.2.3（2026-11-29）

- 新增动态表条数上限 `DYNAMIC_MAX`（默认 40）：本轮解析到的地址优先保留，其余按时间新→旧补，超出上限丢掉最旧的，日志记 `[动态表超出上限 …]`。
- 原因：`DYNAMIC_STICKY_HOURS=24` 会把一天内解析过的所有边缘节点都留着。实测规则数从 31 涨到 56、动态表 22 → 52（其中 32 条是粘性缓存），多出来的一批是安徽本地 CDN 节点（`117.x`、`121.226.x`、`123.148.x`、`223.244.x`、`60.167.x` 等），这类节点常被其它业务共用，规则越多误伤面越大。
- 取舍：上限裁的是旧缓存，不动本轮解析结果，所以 IP 漂移仍跟得住；被裁掉的是「这一小时没再解析到」的历史边缘节点，最坏情况是某个旧节点重新启用时短暂漏拦，等下一轮解析到就会补回。
- `config.conf` 第 2 节新增 `DYNAMIC_MAX`，`README` 补对应说明。
- 测试：`ccb-fulltest.sh` 新增第 28 项断言（把上限临时压到 10，验证动态表真被裁到 1..10 条后复原），全量断言 27 → 28 项。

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
- 修正：手机端 toybox awk 对同一行多个 `|` 拼接会报 `non-terminated string`，改为 `sep` 变量与 `OFS` 拼接，候选的字节与命中计数恢复正常更新。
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
