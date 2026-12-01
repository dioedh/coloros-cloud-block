# 更新记录

## v1.5.4（2026-12-01）

- 修位次判定：开机后系统会重排 OUTPUT 链一次，`ccb_out` 会被挤到 `ADGUARD_OUT` 之前。起初打算让守护持续把 `ccb_out` 拉回 AdGuard 之后，实测发现 AdGuard 自己会周期性把 `ADGUARD_OUT` 重新追加到链尾，任何“紧跟其后”的插入都会被下一次重排推翻，追赶只会变成每 5 分钟一次的无意义重建。改为只校验“存在且唯一”，位次不再跟随：`ccb_out` 只对特定云控 IP 做 REJECT，不做全量 ACCEPT/DROP，不会截断其他模块流量。
- 清掉 v1.5.3 改动后遗留的死函数 `readLive`（状态读取已统一走 `readAt`）。

## v1.5.3（2026-12-01）

- 修三个动作按钮「假成功」：页面 `run()` 把动作结果写进 `ccb-live.txt`，而那个文件就是状态快照本体。执行顺序变成「先 rm 掉快照 → 请求宿主执行（本机宿主不执行、不落盘）→ 读回 → 正好读到快照循环 5 秒后重建的快照」，于是点「最近日志」弹出的是 state.sh 的键值，点「重建规则」「跳转开关」也显示成功但规则根本没动。
- 根治办法是把两种用途彻底分开：新增 `ccb-act.out` 专放动作结果，`run()` 只读写它，绝不再碰 `ccb-live.txt`；同时把三处重复的 fetch 重试循环收敛成一个 `readAt()`。现在宿主不执行时读不到结果，会按 v1.4.6 的设计抛出错误，界面给出等价命令和「复制命令」按钮，不再拿快照冒充动作输出。
- 附带收益：点按钮不再删状态快照，页面不会出现 5 秒空窗。

## v1.5.2（2026-12-01）

- 修打包安装后 WebUI 不可用：`customize.sh` 里 `set_perm_recursive` 先把模块内文件统一压成 0644，之后只对 7 个顶层脚本恢复 0755，漏掉 `webroot/state.sh` 和 `webroot/act.sh`。热加载有额外 chmod 补位所以看不出来，走 Magisk 原生安装（重启生效那条路径）后这两个脚本没有执行位，页面既读不到状态也执行不了动作。现在提权名单补上这两个文件。

## v1.5.1（2026-12-01）

- 修文件权限被 umask 放大：开机服务以 umask 000 运行，重建出来的 `webroot/ccb-live.txt`、`/data/local/tmp/ccb-snap.pid`、`ccb-candidates.tsv`、`ccb-newpkgs.tsv` 都是 666（任何应用可改），快照因此可被伪造、pid 文件可被篡改。`service.sh`、`detect.sh` 顶部统一 `umask 022`，新建文件为 644。
- 修启动日志 pid 空白：`snap_new` 只在启动后 1 秒抓一次 `ps`，开机早期常抓不到，日志出现 `pid=（5s）`。改为轮询读 pid 文件最多 3 次 × 1 秒，仍失败才退回 `ps`（按 `ccb-snap-loop` 标记查）。
- 调整规则位次：`ccb_out` 不再挤在 OUTPUT 首位，改为插到 `ADGUARD_OUT` 跳转之后（无该链则追加链尾），给 AdGuard / 加速类模块让路。守护脚本的“跳转必须在首位”判据同步改为“存在且唯一”，避免改位次后被自己反复判异常重建。
- 实测 `ccb_out` 规则对 127.0.0.1 与私有网段命中为 0，只按云控 IP 做 REJECT，位次后移不影响屏蔽效果，也不会吃掉本地代理流量。

## v1.5.0（2026-12-01）

- 修 v1.4.9 的升级迁移写反了：旧格式循环（v1.4.5～v1.4.8，cmdline 里只有 `state.sh` 和 `ccb-live.tmp`）被当成「已在跑」直接认领保留，导致新代码永远不起带去重的新循环——实测热加载后跑的仍是旧循环，`cmp` 去重和 `ccb-snap-loop` 标记都没生效，快照仍每 5 秒无条件重写。
- 现在旧格式循环一律 `kill -9` 并记一条「旧格式，已换成新版」，由新代码起带 `ccb-snap-loop` 标记的循环；只有带标记的循环才参与单实例认领。
- 继承 v1.4.9 的两项：认领判据改为独有标记 `ccb-snap-loop`（不再误杀 cmdline 里提到 `ccb-live.tmp` 的无关进程）、快照内容未变不写盘。

## v1.4.9（2026-12-01）

- 修快照循环认领判据过宽：v1.4.8 用 `*ccb-live.tmp*` 匹配进程 cmdline，凡命令行里提到这个文件名的进程都会被当成快照循环 `kill -9`——实测中一条带 `grep "ccb-live.tmp"` 的普通排查命令就被自己杀掉了（SIGKILL）。现在改为匹配循环 cmdline 末尾的独有标记 `ccb-snap-loop`，误伤面几乎为零。
- 兼容旧版循环：判据同时认 `state.sh` 与 `ccb-live.tmp` 同时出现在 cmdline 的旧格式，保证从 v1.4.5～v1.4.8 升级上来时旧循环能被正常收掉，不会新旧两代并存。
- 快照内容未变不写盘：循环里先 `cmp` 比较临时文件与现有快照，内容相同就丢弃临时文件、不执行 `mv`。快照 14 个键里只有 `UPD` 会随刷新变化，其余多数时间完全一致，因此写盘量从约 2.2 MB/天降到接近 0，`mtime` 也从「5 秒前」变成「状态最后一次真正变化的时间」。
- 顺带修掉临时文件残留：内容相同丢弃时会显式 `rm -f ccb-live.tmp`，避免每次比较都留一个临时文件。

## v1.4.8（2026-12-01）

- 修快照循环起双实例：`service.sh` 原来只凭 `/data/local/tmp/ccb-snap.pid` 里的 pid 判断「是否已在跑」，pid 文件被覆盖、失效或热加载时序错开时就判成「没在跑」并新建，实测出现两条 `ccb-live.tmp` 循环并存，同时写同一个临时文件。现在改成遍历 `/proc` 按 cmdline 认领：留一条、多余的 `kill -9` 并记日志，一条都没有才新建。
- 新建后不再依赖 `$$` 回写 pid，改用 `ps` 找到真实快照循环的 pid 再写 `ccb-snap.pid`，避免 `setsid` 后 pid 与 pid 文件对不上。
- 已存在循环时只校正 pid 文件，不重启循环，避免每次 `service.sh` 都被守卫拉起时反复中断快照。

## v1.4.7（2026-12-01）

- 补卸载清理：v1.4.5 新增的 `/data/local/tmp/ccb-snap.pid` 没进 `uninstall.sh` 的删除清单，卸载后会留一个几字节的 pid 文件。现补上。
- 说明一处查证结论：快照循环进程本来就会被 `uninstall.sh` 的 cmdline 兜底扫到并杀掉（它遍历 `/proc`，命中 `coloros-cloud-block` 即 `kill -9`），所以卸载后不会残留空转进程，本次只修文件残留。
- 页面刷新失败时残留的旧标记 `ui2` 统一为 `ui4`，页面标记全站一致。

## v1.4.6（2026-12-01）

- 修 WebUI 动作按钮「点了没反应」：在这个宿主上 `ksu.exec` 的结果不回传，三个动作按钮原来失败后只打一行报错，用户看不出到底执行了没有，也无从补救。
- 现在按钮失败时直接把等价命令原样摆出来（`CCB_ACT=rebuild` / `CCB_ACT=promo CCB_ARG=on|off` / `CCB_ACT=log`），并提供「复制命令」按钮，粘贴到面具「操作」面板或 root 终端即可执行，动作不再是死路。
- 页面底部增加宿主限制说明，明确哪些情况下按钮只给命令；页面版本标记 `ui3` → `ui4`。
- 修热加载丢执行位：`adb push` 不保留文件权限，`webroot/state.sh`、`webroot/act.sh` 热加载后会退回 644；安装包内本来就是 755，只有热加载路径受影响。现已在热加载脚本里推送后自动补回 755。

## v1.4.5（2026-12-01）

- 修 WebUI 读不到数据：部分 WebUI 宿主（如 a13e300 的 KernelSU WebUI 装在 Magisk 上）能调 `exec`/`spawn`，但结果不回传、命令写文件的副作用也不落盘，页面只能读到空结果。
- 状态改为**快照文件**通路：`service.sh` 启动一条 root 常驻循环，每 5 秒执行一次 `webroot/state.sh`，结果原子写入 `webroot/ccb-live.txt`（先写 `.tmp` 再 `mv`）。页面只用 `fetch` 读这个文件，不调 `exec`、不等回调，与宿主实现无关。
- 页面首次载入即直接读快照，之后每 5 秒自动刷新；读不到快照时才退回原有的 `exec` 通路。
- 快照循环带 pid 文件与 cmdline 校验，重复启动不会起第二条；热加载（单次模式）也会把它补起来。
- 移除临时诊断代码：页面内的图钉标记与写 `/data/local/tmp/ccb-diag.txt` 的自检已删除。
- 页面版本标记更新为 `ui3`。

## v1.4.4（2026-12-01）

- 新增 KSU / APatch WebUI 入口 `webroot/index.html`：在 KernelSU、APatch 的 WebUI 里直接打开模块页面，可看实时状态并执行动作。Magisk 没有 WebUI，走原来的「操作」按钮不变。
- 页面显示：版本、出站/入站规则数、v6 出站、uid 断网规则、动态表条数、最近刷新时间，以及刷新循环 / 上传侦察 / 守护 / 音量键跳转四个开关的运行状态。
- 页面动作：刷新状态、重建规则（跑一次 `service.sh`）、切换音量键跳转开关（`promo on|off`）、查看最近 15 行日志。
- 实现方式：`webroot/state.sh`、`webroot/act.sh` 两个脚本独立放在模块目录里，页面只通过 `ksu.exec` 执行一条短命令 `sh /data/adb/modules/coloros-cloud-block/webroot/state.sh`。不用 base64、不走管道，绕开宿主对命令长度与特殊字符的限制；返回格式兼容字符串 / `{stdout}` / `{output}` / 纯回调四种宿主实现，宿主无响应时 8 秒内报错，不会一直转圈。
- 没有 `ksu.exec` 接口时（普通浏览器打开、Magisk 环境）页面给出明确提示，不会静默失败。

## v1.4.3（2026-12-01）

- 音量键跳转改为与 GitHub 加速模块一致的实现：删掉常驻的 `ccb-volkey.sh`（原来 setsid 一个 `getevent` 常驻读 `/dev/input`，还要靠双按 2 秒判手势），改成点面具「操作」按钮时用 `action.sh` 按需读一次按键——音量+ 打开作者仓库列表，音量- 只打印链接不跳转。平时音量键完全不经过模块。
- 新增 `key_wait()` 与四个返回码：0=音量+、1=音量-、2=开关关、3=自动化跳过、4=getevent 不可用/没识别。`ST_KEYS=0` 时点「操作」不等键，直接打开模块主页。
- 新增跳转总开关：`sh action.sh promo off|on`，状态存 `/data/adb/ccb-promo`；另有 `sh action.sh repo` 直接开主页、`sh action.sh rel` 单独等键。
- 自动化安全：带 `CCB_NO_KEY=1` 或 stdin 非终端（adb / 热加载 / 测试脚本）直接跳过等键，不会把自动化调用卡在 `getevent` 上。
- 按键不再按 `/dev/input/eventN` 写死节点匹配，改成按 `KEY_VOLUMEUP/DOWN` 事件名匹配（同一台机的音量键会在不同节点之间飘）。
- 升级兼容：`service.sh` 启动时按 `/proc/*/cmdline` 把旧版还活着的 `ccb-volkey.sh` 连同它的 `getevent` 收掉，并清 pid 与 FIFO，不会留僵尸进程。
- `customize.sh` 的 chmod 清单、包内文件表、README 目录与章节同步去掉 `ccb-volkey.sh`。

## v1.4.2（2026-12-01）

- 重装保留原配置：`customize.sh` 检测旧模块目录的 `/data/adb/modules/coloros-cloud-block/config.conf`，存在且非空就以它为底稿替换包内默认，并把包内新增的 `KEY=` 行补到末尾；只有全新安装或旧配置为空时才落默认值。此前每次刷入都用包内默认覆盖，自己改过的静态表、动态域名、开关全部丢失。
- 安装提示区分两条路径：保留成功打「已保留原有 config.conf，并补入本版新增配置项」，未找到旧配置打「未发现旧配置，使用包内默认 config.conf」，装完即可判断走的是哪条。

## v1.4.1（2026-12-01）

- 收口发布：把此前未单独发版的 v1.3.5、v1.3.6 两次修复合并到本版。`ccb-guard.sh` 的规则数比对留 20% 容差（原来每轮恒判规则缺失、无条件重建）；`service.sh` 的 `kill_dupes()` 加 `is_refresh_loop()` 身份闸门（pid>1、cmdline 含 `service.sh` 与 `while`），并硬性排除 `pid<=1`，杜绝把 init 名下进程当重复循环误杀。
- 真机回归：重启后 v1.3.6 装机运行，快检 49 项全 PASS，全量 98 项全 PASS / 0 FAIL / 0 WARN（另 2 项在装机态按 SKIP 处理）。

## v1.3.6（2026-12-01）

- **致命修复：`service.sh` 的 `kill_dupes()` 会杀掉 init 名下所有子进程**。原逻辑用 `ps -A -o PID,PPID,ARGS | awk '$3 == "sleep" && $4 == iv {print $2}'` 取「执行 `sleep <间隔>` 的父 pid」当候选，但刷新循环 shell 被杀后它手上的 `sleep 3600` 会变成孤儿、被 init 收养（父 pid=1），于是候选里出现 `1`；随后 `awk '$2 == pp'` 把 **init 的全部子进程**逐个 `kill -9` —— zygote64、magiskd、其它模块守护一起死，表现是全机应用崩溃 + root 断连（`Cannot connect to daemon`），且因为是 SIGKILL 没有任何 tombstone。`kill -9 1` 对 init 本身无效，所以 init 活着、zygote 被重拉，掩盖了现场。
- 现在 `kill_dupes()` 加三道闸：① 候选 pid 必须 > 1，且不等于当前脚本自身；② 新增 `is_refresh_loop()`，要求 `/proc/<pid>/cmdline` 同时命 `service.sh` 与 `while`（后者只存在于 `start_loop` 的 `-c` 命令串，一次性执行的 `service.sh` 没有）；③ 杀子进程时硬性排除 `pid <= 1`。任一闸不通过只记一条 `跳过非本模块循环 pid=<n>`，绝不下手。
- 顺带说明一个已知取舍：极端情况下若系统无 `setsid` 走 `refresh_loop` 兜底分支，其 cmdline 不含 `while`，会被第二道闸判为非循环而跳过（漏杀），结果是可能并存两条循环——这是刻意选的安全侧，误杀代价远大于漏杀。

## v1.3.5（2026-12-01）

- 修 `ccb-guard.sh` 规则数比对恒判缺失：原来拿 `ccb-ips` 行数当应达规则数，但规则装进 iptables 后会去重（同一 IP 既在静态表又在本轮解析结果里），实际条数恒少于该行数（实测 31 vs 32），于是每轮都判「出站规则不足」并无条件重建规则。默认 300 秒间隔下等于每 10 分钟白重建一次；把间隔调小就会连续重建（实测连续三波，并连带把测试进程打崩）。现在改为留 20% 容差，只有规则真掉两成以上才判缺失。
- 热加载补起刷新循环：`hotload.sh` 一直用 `CCB_NO_LOOP=1` 调 `service.sh`（只换文件、不重启循环，靠老循环继续跑），但老循环可能已被系统回收。一旦它不在，热加载后就没有任何自动刷新，只能等守护 `GUARD_FAILS × GUARD_INTERVAL`（默认最长 10 分钟）之后才补。现在热加载末尾会检测循环是否在，不在就补起一个（`DYNAMIC_ENABLE` 关闭时不补）。
- 测试脚本重写为单一「总检测」入口 `ccb-test.sh`（只在本地/设备运行，不进模块包、不上传）：默认全量 100 项，`-q` 快检 51 项，`-l` 在循环缺失时自愈。相对旧版：等待统一超时判失败、进程一律按真实 cmdline 探测不信 pid 文件、规则条数与 `ccb-ips` 实际条目比、外网判据降为提示、跑完清理全部临时产物；新增「模块目录无测试脚本」「`DYNAMIC_MAX` 与 `service.sh` 兜底一致」两条防回归。

## v1.3.4（2026-11-30）

- 动态表上限 `DYNAMIC_MAX` 默认值 40 → 24。实测 40 条会被本地运营商 CDN 顶满（`223.244`、`60.167`、`60.171`、`117.66`、`117.68`、`58.243`、`121.226`、`122.188/189`），那批节点常被其它业务共用，规则堆多了误伤面变大。24 约等于 10 个域名各 2~3 条，跟得上 IP 漂移。
- 收紧后实测：动态表 40 → 24 条、出站规则 55 → 47 条；被裁的 16 条都是上一轮解析到、本轮已不再解析的历史缓存（`111.206.29.x`、`111.206.30.x`、`122.188/189`、`58.243`、`60.171`、`61.155`），静态表 `111.206` 段仍有 13 条兜底，主通道核心地址不受影响。
- 已知副作用：上限调低后，若某一轮 10 个域名一次解析出超过 24 个地址，超出部分连本轮结果也会被裁（裁剪只保证「本轮优先于历史」，不保证「本轮全保留」），此时最多一小时的漏拦窗口，下一轮刷新会补回。需要更严的取舍可把该值调回去。
- `service.sh` 里的兜底值（配置项非法时使用）同步改为 24，README 说明与测试脚本 C6 的兜底值一并更新。

## v1.3.3（2026-11-30）

- 修 `ccb-volkey.sh` 关闭/重启后残留孤儿 `getevent`：真正的读端是 `timeout` 的子进程，原来只 `kill -9` 掉 `timeout`，子进程继续读 `/dev/input`（实测关闭监听后仍剩 1 个，要等下次按键写已关闭的管道才退出）。根因还有一层：读循环是整块阻塞的 `while read ... done < FIFO`，mksh 在 `read` 阻塞期间不执行 trap，实测 TERM 发了两次脚本还活着，`service.sh` 只能 `kill -9`，trap 等于从来不会跑。现在读循环改成每秒醒一次的 `read -t 1`，trap 能立刻生效；另加 `ccb-volkey.sh --reap` 兜底收尸（按 fd1 指向本模块 FIFO 找 getevent），`service.sh` 停止/重启前、热加载重启监听前都会调一次。
- 修 `uninstall.sh` 漏清 `/data/local/tmp/ccb-volkey.fifo`：卸载后残留一个失效 FIFO。
- `ccb-volkey.sh` 停止流程改成「先撤 pid 文件 → 监听每秒核对身份自己退 → 兜底 TERM/-9 → `--reap` 收 getevent」，`service.sh` 起新实例前也会先等旧实例退完，避免短暂出现两个监听。
- 修 `customize.sh` 遗漏 `ccb-volkey.sh` 执行位：安装后该文件是 0644，与其他脚本不一致（不影响运行，只是权限不齐）。
- 测试入口合并成单一脚本 `ccb-test.sh`（旧的 quick/check/fulltest 三份已删除）：`quick` 约 11 秒 30 项，`full` 约 4 分钟 82 项；新增入站/出站规则数一致、跳转在首位、pid 与 cmdline 一致、只统计本模块自己的 `getevent`（按 fd 指向 FIFO 判定，不被别的模块污染）、FIFO 残留、状态新鲜度、日志上限、数值兜底；`full` 带 trap，中途失败也一定复原配置。
- 测试不再留副作用：`full` 开跑前把 `ccb-dyn` / `ccb-dyn.cur` / `ccb-extra` / `ccb-candidates.tsv` / `ccb-newpkgs.tsv` / `ccb-pkgmap.prev` 备份到 `/data/local/tmp/ccb-test-bak`，每个用例结束与最终复原都原样还原。之前 C6 把 `DYNAMIC_MAX` 压到 10 裁动态表，被裁掉的粘性缓存条目不会自己回来，跑一次测试就永久少几条规则。

## v1.3.2（2026-11-30）

- 音量+入口改双击手势：面具前台 **2 秒内连按两次** 音量+ 才跳仓库页，单按只当普通调音量（修在面具里调音量就误弹浏览器的体验问题）。
- 修 `ccb-volkey.sh` 读配置截断：`VOLKEY_REPO_URL` 自带 `=`，原来用 `cut -d= -f2` 把地址截成 `https://github.com/dioedh?tab`，现在整条取回。
- 修监听空转：原来把多台输入设备一起交给 `getevent`，只要有一个打不开就立刻退出，循环变成每秒几百次的紧循环（占 CPU、还会被杂散按键事件抓乱）。改为先探测挑一个能阻塞读的设备再常驻，流断时退避 1 秒重挑。
- 补单实例兜底：启动先写 pid，再按 cmdline 清掉同路径旧实例，避免 pid 被覆盖后越起越多。
- `action.sh` 的音量+入口段增加「开关: 开/关」「地址: …」两行，关闭时给开启方法。
- 快速回归新增「单按不跳」「连按两次跳一次」「跳转 URL 未截断」断言，共 16 项。

## v1.3.1（2026-11-29）

- 新增音量+入口（宣传用）：新增 `ccb-volkey.sh`，面具 App 在前台时按一次音量+ 直接用浏览器打开 `VOLKEY_REPO_URL`（默认作者仓库列表）；不在面具里不动作，不拦截正常音量键。
- `config.conf` 新增第 11 节：`VOLKEY_REPO_ENABLE`（默认 1，写 0 关闭并退出监听）、`VOLKEY_REPO_URL`。
- `service.sh` 负责按开关启停监听（单实例、`kill_strays` 收孤儿），`action.sh` 增加该入口的运行状态，`uninstall.sh` 清 pid 文件。
- 版本号按你的要求直接用 v1.3.1（versionCode 26）。

## v1.2.17（2026-11-29）

- 修 `ccb-guard.sh` 规则数核对恒为 0：v1.2.4 起出站默认改成 `REJECT`，核对却还在 `grep -c ' -j DROP'`，于是每两次检查（约 10 分钟）就误判「出站规则不足(0/N)」并重建一次。改为统计 `DROP|REJECT`，重建日志里的同款计数同步修正。


- 面具「操作」面板标题从模块 id 改成读 `module.prop` 的 `name`，显示为「ColorOS 远程风控机制研究」；改名后标题自动跟着走，不用再单独维护。
- 无功能改动：规则、链、配置项与 v1.2.16 完全一致。

## v1.2.16（2026-11-29）

- 模块改名：`module.prop` 的 `name` 改为「ColorOS 远程风控机制研究」，`description` 同样改成研究向表述；安装提示同步。
- 无功能改动：规则、链、配置项、脚本逻辑与 v1.2.15 完全一致（纯展示文案变更）。

## v1.2.15（2026-11-29）

- 新增 `DISCLAIMER.md`（免责声明与研究说明），README 顶部加摘要与链接；标题与开头改为「远程风控机制研究」表述。
- 无功能改动：规则、链、配置项、脚本逻辑与 v1.2.14 完全一致。

## v1.2.14（2026-11-29）

- 统计口径统一成 `DROP|REJECT`：action 面板、状态文件 `v4_rules/v6_rules`、上一轮命中日志都不再把 REJECT 模式显示为 0（此前面板 `出站 DROP: 0`、状态 `v4_rules=0`，实际链里有 29 条 REJECT）。
- 修 `/proc/<pid>/cmdline` 读取卡死：被检查 pid 恰好退出后，`tr < /proc/.../cmdline` 会一直不返回（实测把 `service.sh` 和整轮自检挂住），全部改成 `cat ... | tr ...` 管道写法，进程没了立刻 EOF。
- `uninstall.sh` 补清侦察锁目录 `/data/adb/ccb-detect.lock`；`ccb-check.sh` 全部 iptables 调用补 `-w 5`，不再因抢锁误报"链缺失"。
- `ccb-fulltest.sh` 去掉调试用的 `sh -x` 与 `DBG` 输出，不再往设备写 70KB trace。

## v1.2.13（2026-11-29）

- 修 v1.2.12 引入的跳转重复缺陷：`-C` 在锁被占时返回 4（不是 1），旧写法把它当「规则不存在」又去 `-A`，`service.sh` / `detect.sh` / `guard` 每轮都加，实测堆到 `OUTPUT -j ccb_out` 31 条、`OUTPUT -j ccb6_out` 31 条、`ccb_out -j ccb_detect` 6 条。
- 新增 `jump_unique`：先把重复跳转删到 ≤1 条，再用 `-C` 判断（0 已存在 / 4 锁忙本轮不动 / 1 不存在才添加），所有跳转改走它；计数规则 `add_rule` 同样只在 rc=1 时添加。
- 启动即自愈：`ensure_chains` 每轮调用 `jump_unique`，已堆积的重复跳转会被自动收敛到一条。

## v1.2.12（2026-11-29）

- 与其它会改 iptables 的模块（实测 AdGuard Home 模块 `/data/adb/agh`）共存修补：所有 `iptables`/`ip6tables` 调用统一走 `ipw` 包装，带 `-w 5` 锁等待，遇到锁被占（退出码 4）再重试一次；对方每 5 秒做一次规则自检，抢锁很频繁，原来不带超时会无限排队。
- 守护增加「规则数量核对」：按 `/data/adb/ccb-ips` 的条数核对 `ccb_out` 里的 DROP 数量，少一条就计一次异常，连续两次直接重建，避免锁争用导致规则只灌进去一部分而无人发现。
- `customize.sh` 安装提示改成从 `module.prop` 读版本号，不再写死老版本。
- 自检脚本里的 `iptables` 调用也全部带 `-w 5`，避免被别人的锁拖死整轮自检。

## v1.2.11（2026-11-29）

- 新增宣传入口：`config.conf` 加 `REPO_OPEN` / `REPO_URL`。`REPO_OPEN=1` 时点面具里的「操作」按钮直接用浏览器打开仓库页；默认 0，按钮照常显示状态面板，仓库地址只在面板末尾显示一行。面具的 Action 输出是纯文本、链接点不动，所以只能做成「整颗按钮直接跳转」。

## v1.2.10（2026-11-29）

- 侦察计数规则改成只按 `uid + 目的 IP` 匹配（去掉 `-p` / `--dport`）。原来同一 IP 换端口会被拆成多条候选、每条各自累计字节，谁也到不了晋升阈值；现在换多少端口都累计在一行。候选表 key 同步归一成 `uid|IP`，端口/协议列写 `*`，旧表就地合并、不丢历史字节。
- 新增 `ccb6_detect`：v6 侧的候选也挂计数规则（`-d IP/128`），`scan` 接受 v6 目标；计数器同时读 v4/v6 两条链，按 `uid|IP` 汇总后再比对阈值。
- 新增规则同步：候选过期或被手动删掉后，对应计数规则同轮摘除；老的分端口规则自动换成一条 `uid+IP` 规则。此前过期候选的规则会一直留在链上占槽位。
- 自动晋升改为默认关（`DETECT_AUTOPROMOTE=0`）。原因是晋升是整机按 IP 封，误伤共用 CDN 的代价高于漏拦；实测自己 shell 下载 GitHub 的 `185.199.110.133:443` 就进了候选，若多几次命中足以被晋升。要恢复自动封把配置写 1。
- 卸载/关闭侦察时清 `ccb6_detect` 链与新增临时文件（`ccb-detect.ctr6`、`ccb-detect.counters6`、`ccb-detect.keys`）。
- 修 `ss` 解析：带方括号的 v6 目标（`[2408:...]:443`）原来会多剥一段，地址被截成 `::ffff` 这类假值，进而挂不上计数规则；改为先剥端口再剥方括号。
- 新增侦察互斥锁（`/data/adb/ccb-detect.lock`）：常驻进程与单次模式（自检/手动采样）共用采样文件，同时跑会互相清空，实测会导致候选和规则凭空消失。
- 测试：`ccb-fulltest.sh` 从 38 项扩到 43 项（断言总数 38 → 43），用假 `ss` 造观测验证「同 IP 两端口只挂一条规则」「v6 候选进 ccb6_detect」「候选删掉后两条规则都摘除」。

## v1.2.9（2026-11-29）

- 补齐 IPv6 的按 uid 断网：新增 `ccb6_uid` 链，`BLOCK_UIDS` / `PKG_BLOCK_ENABLE` 命中的 uid 在 v6 侧同样丢弃出站连接。此前 v6 只有域名/IP 层，同一个进程换成 v6 连接就绕过了 uid 断网。
- 补齐 AAAA 获取：实测 Magisk busybox 的 `nslookup` 只回 A 记录、本机 `ping6` 解析不了域名（`ping6: bad address`），改走 DoH 的 JSON 接口（`IPV6_DOH` / `IPV6_DOH_URL` / `IPV6_DOH_FALLBACK` / `IPV6_DOH_TIMEOUT`）。有 curl 用 curl，没有退 busybox wget。
- 状态与日志：`ccb-status` 新增 `uid6_rules`、`v6_dyn`；刷新日志带 `v6源=` 与 `u6=`；`action.sh` 增加 v6 uid 计数。
- 清理：卸载删 `ccb6_uid` 链与 `/data/adb/ccb-doh.tmp`；`IPV6_ENABLE` 改回 0 时连带清掉 `ccb6_uid`。
- 实测结论：当前 10 个配置域名全部没有 AAAA 记录，v6 域名单目前为空转；这次补齐的价值是「对方上 v6 当轮就生效」，以及 uid 层不再留 v6 缺口。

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
