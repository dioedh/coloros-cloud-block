# tools

模块之外的本机运维脚本。不随模块包分发，也不参与 CI 构建。

- `detect-all.ps1` — 全面检测，唯一的断言源。按骨架基线 `dioedh/magisk-module-baseline` 的范式做：静态结构直接调骨架 `tools/check.ps1`，运行态经 adb 直查。`-Mode quick|full`、`-StaticOnly`（设备离线只跑本地静态层）、`-NoStatic`（热加载后只验运行态）
- `ccb-hotload.ps1` — 把构建目录热加载到设备，可选跑检测。`-Src build -Mode full`
- `ccb-release.ps1` — 打包（含基线静态检查）→ 热加载 → 检测 → 交付说明
- `hotload.sh` — `ccb-hotload.ps1` 使用的设备端脚本

`adb` 优先从 PATH 取，取不到回落到 `C:\Users\83845\platform-tools\adb.exe`。多设备时用 `-Serial` 或环境变量 `CCB_SERIAL` 指定，不要省略。
