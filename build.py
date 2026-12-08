# -*- coding: utf-8 -*-
"""coloros-cloud-block 打包器

以本目录的成品文件为准直接打包。模块已移除 KSU WebUI 与配套快照循环，
因此不再需要重算 service.sh 内容指纹：包内文件即源文件，逐字节一致。

用法：python build.py
"""
import io, os, zipfile

SRC = os.path.dirname(os.path.abspath(__file__))
OUTDIR = os.path.dirname(SRC)

# 跳构建产物与「仓库有、模块不需要」的内容：build.ps1 是本地打包壳，build.py 是打包器本体，
# .git / .github / docs 都在仓库根，不排除的话 CI 打出的包会多 130 KB 无关内容。
SKIP = {'build.py', 'build.ps1', '__pycache__', 'dist', '.git', '.github', 'docs', '.gitignore'}


def collect(src_dir):
    """列出要打进包的 (压缩内路径, 本地绝对路径)，按路径排序保证可复现。"""
    files = []
    for root, dirs, names in os.walk(src_dir):
        dirs[:] = [d for d in dirs if d not in SKIP]
        for n in sorted(names):
            if n in SKIP or n.endswith('.py') or n.endswith('.pyc'):
                continue
            full = os.path.join(root, n)
            files.append((os.path.relpath(full, src_dir).replace('\\', '/'), full))
    files.sort()
    return files


def read_meta(src_dir):
    """从 module.prop 取版本，缺字段直接失败，不生成版本不明的包。"""
    prop = io.open(os.path.join(src_dir, 'module.prop'), encoding='utf-8').read()
    pair = {}
    for line in prop.splitlines():
        if '=' in line:
            k, v = line.split('=', 1)
            pair[k.strip()] = v.strip()
    ver, code = pair.get('version'), pair.get('versionCode')
    if not ver or not code:
        raise SystemExit('module.prop 缺少 version 或 versionCode')
    return ver, code


def build(src_dir):
    ver, code = read_meta(src_dir)
    files = collect(src_dir)
    # CI 里必须落在仓库内（workflow 的 files: dist/*.zip 才取得到），
    # 之前统一写仓库父目录，Release 建出来是空的、job 却照样 success。
    # 本地仍输出到上级目录，保持原有习惯。
    if os.environ.get('GITHUB_ACTIONS') == 'true':
        outdir = os.path.join(src_dir, 'dist')
        os.makedirs(outdir, exist_ok=True)
    else:
        outdir = OUTDIR
    out = os.path.join(outdir, 'coloros-cloud-block-%s.zip' % ver)
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_STORED) as z:
        for arc, full in files:
            zi = zipfile.ZipInfo(arc, date_time=(2026, 12, 2, 0, 0, 0))
            zi.external_attr = (0o644 & 0xFFFF) << 16
            with io.open(full, 'rb') as f:
                z.writestr(zi, f.read())
    print('built %s %d bytes %d entries' % (out, os.path.getsize(out), len(files)))
    print('version=%s versionCode=%s' % (ver, code))
    return out


if __name__ == '__main__':
    build(SRC)
