# -*- coding: utf-8 -*-
"""coloros-cloud-block 打包器

以本目录的成品文件为准直接打包，产物落在本目录的 dist/：
  coloros-cloud-block-<version>.zip
  coloros-cloud-block-<version>.zip.sha256

包内只放本体：构建脚本、文档、检查工具、运行数据一律排除（发布规范 一.1）。
包内另带 build-info.txt（id/版本/commit/时间/机器），装出问题时可定位到具体构建。
"""
import hashlib
import io
import os
import socket
import subprocess
import zipfile
from datetime import datetime, timezone

SRC = os.path.dirname(os.path.abspath(__file__))
OUTDIR = os.path.join(SRC, 'dist')

# 目录级排除
SKIP_DIRS = {'dist', 'tools', '.git', '.github', 'docs', 'src', '__pycache__'}
# 文件级排除：打包器与本地打包壳不进包；文档、PowerShell、Python 一律不进包
SKIP_FILES = {'build.py', 'build.ps1'}
SKIP_EXT = {'.py', '.pyc', '.ps1', '.md'}
# 备份与临时文件一律不进包：config.conf.bak、xxx.tmp、xxx.orig、编辑器尾巴 xxx~
# 这些后缀不一定落在扩展名位（如 config.conf.bak_before_merge），所以按子串判
SKIP_MARK = ('.bak', '.tmp', '.orig', '.rej', '.swp', '~')


def read_meta(src_dir):
    """从 module.prop 取身份，缺字段直接失败，不生成版本不明的包。"""
    prop = io.open(os.path.join(src_dir, 'module.prop'), encoding='utf-8').read()
    pair = {}
    for line in prop.splitlines():
        if '=' in line:
            k, v = line.split('=', 1)
            pair[k.strip()] = v.strip()
    for key in ('id', 'version', 'versionCode'):
        if not pair.get(key):
            raise SystemExit('module.prop 缺少 %s' % key)
    return pair


def collect(src_dir):
    """列出要打进包的 (压缩内路径, 本地绝对路径)，按路径排序保证目录结构稳定。

    点开头的一律不进包：仓库根上的 .gitattributes / .gitignore、macOS 的 .DS_Store
    都是版本控制或编辑器的元文件，不是模块本体。CI 在仓库根打包、本地在构建目录打包，
    两边看到的文件集因此不同——放行它们会让发出去的包和本地验过的包不是同一个东西。
    """
    files = []
    for root, dirs, names in os.walk(src_dir):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS and not d.startswith('.'))
        for n in sorted(names):
            if n.startswith('.'):
                continue
            if n in SKIP_FILES:
                continue
            if os.path.splitext(n)[1].lower() in SKIP_EXT:
                continue
            if any(m in n.lower() for m in SKIP_MARK):
                continue
            full = os.path.join(root, n)
            arc = os.path.relpath(full, src_dir).replace('\\', '/')
            files.append((arc, full))
    files.sort()
    return files


def git_commit(src_dir):
    try:
        out = subprocess.check_output(
            ['git', '-C', src_dir, 'rev-parse', '--short', 'HEAD'],
            stderr=subprocess.DEVNULL)
        return out.decode('utf-8', 'ignore').strip() or 'unknown'
    except Exception:
        return 'unknown'


def build_info(meta, src_dir):
    lines = [
        'id=%s' % meta['id'],
        'version=%s' % meta['version'],
        'versionCode=%s' % meta['versionCode'],
        'commit=%s' % git_commit(src_dir),
        'built=%s' % datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'host=%s' % socket.gethostname(),
    ]
    return ('\n'.join(lines) + '\n').encode('utf-8')


def build(src_dir):
    meta = read_meta(src_dir)
    ver = meta['version']
    files = collect(src_dir)
    os.makedirs(OUTDIR, exist_ok=True)
    out = os.path.join(OUTDIR, '%s-%s.zip' % (meta['id'], ver))

    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
        for arc, full in files:
            zi = zipfile.ZipInfo(arc, date_time=(2026, 12, 2, 0, 0, 0))
            # .sh 必须 0755：Magisk 按包内权限落盘，644 会让脚本调不起来
            mode = 0o755 if arc.lower().endswith('.sh') else 0o644
            zi.external_attr = (mode & 0xFFFF) << 16
            with io.open(full, 'rb') as f:
                z.writestr(zi, f.read())
        zi = zipfile.ZipInfo('build-info.txt', date_time=(2026, 12, 2, 0, 0, 0))
        zi.external_attr = (0o644 & 0xFFFF) << 16
        z.writestr(zi, build_info(meta, src_dir))

    digest = hashlib.sha256()
    with io.open(out, 'rb') as f:
        for chunk in iter(lambda: f.read(65536), b''):
            digest.update(chunk)
    sha = digest.hexdigest()
    with io.open(out + '.sha256', 'w', encoding='ascii', newline='\n') as f:
        f.write(sha + '\n')

    size = os.path.getsize(out)
    print('built %s' % out)
    print('  %d bytes, %d entries' % (size, len(files) + 1))
    print('  version=%s versionCode=%s' % (ver, meta['versionCode']))
    print('  sha256=%s' % sha)
    return out


if __name__ == '__main__':
    build(SRC)
