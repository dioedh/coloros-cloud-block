"""把仓库根目录的模块文件打成 Magisk 可刷的 zip，输出到 dist/。

用法：python3 build.py
"""

import os
import re
import zipfile

ROOT = os.path.dirname(os.path.abspath(__file__))

FILES = [
    ('module.prop', 0o644),
    ('config.conf', 0o644),
    ('service.sh', 0o755),
    ('uninstall.sh', 0o755),
    ('action.sh', 0o755),
    ('detect.sh', 0o755),
    ('ccb-guard.sh', 0o755),
    ('ccb-promote.sh', 0o755),
    ('customize.sh', 0o755),
    ('README.md', 0o644),
    ('CHANGELOG.md', 0o644),
    ('DISCLAIMER.md', 0o644),
    ('docs/ENDPOINTS.md', 0o644),
    ('webroot/index.html', 0o644),
    ('webroot/state.sh', 0o755),
    ('webroot/act.sh', 0o755),
    ('skip_mount', 0o644),
    ('META-INF/com/google/android/update-binary', 0o755),
    ('META-INF/com/google/android/updater-script', 0o644),
]


def module_version():
    with open(os.path.join(ROOT, 'module.prop'), encoding='utf-8') as f:
        m = re.search(r'^version=(.+)$', f.read(), re.M)
    if not m:
        raise SystemExit('module.prop 里没有 version')
    dash = m.group(1).strip()
    return dash


def main():
    ver = module_version()
    zip_path = os.path.join(ROOT, 'dist', f'coloros-cloud-block-{ver}.zip')
    os.makedirs(os.path.dirname(zip_path), exist_ok=True)
    if os.path.exists(zip_path):
        os.remove(zip_path)

    # 模块 zip 用存储方式打包：与设备上正在用的包保持一致的封装习惯，也便于逐字节比对
    with zipfile.ZipFile(zip_path, 'w', zipfile.ZIP_STORED) as z:
        for name, mode in FILES:
            with open(os.path.join(ROOT, name), 'rb') as f:
                data = f.read()
            info = zipfile.ZipInfo(name)
            info.external_attr = (0o100000 | mode) << 16
            info.date_time = (2026, 11, 28, 21, 10, 0)
            info.create_system = 0
            info.compress_type = zipfile.ZIP_STORED
            z.writestr(info, data)

    print('built', zip_path, os.path.getsize(zip_path), 'bytes', len(FILES), 'entries')


if __name__ == '__main__':
    main()
