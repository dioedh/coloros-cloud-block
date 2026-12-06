# -*- coding: utf-8 -*-
"""coloros-cloud-block 打包器

替代丢失的 build_ccb.py：直接以本目录的成品文件为准打包，构建时重算 service.sh
的内容指纹，保证快照循环能识别内容变化并自动换新循环。

用法：python build.py
"""
import hashlib, io, os, re, sys, zipfile

SRC = os.path.dirname(os.path.abspath(__file__))
OUTDIR = os.path.dirname(SRC)
# 只跳构建产物与「仓库有、模块不需要」的目录：.git / .github / docs 都在仓库根，
# 不排除的话 CI 打出来的包会多 130 KB 无关内容（.git 的 pack 文件），本地包却没有，
# 两边产物对不上。
SKIP = {'build.py', 'fix_v1510.py', '__pycache__', 'dist', '.git', '.github', 'docs', '.gitignore'}


def resign(src_dir):
    """重算 service.sh 指纹：先把指纹字段归一成占位符再算，避免自引用。"""
    p = os.path.join(src_dir, 'service.sh')
    t = io.open(p, encoding='utf-8').read()
    m = re.search(r'(?m)^SNAPSIG=([0-9a-f]{8})$', t)
    if not m:
        return None
    old = m.group(1)
    norm = re.sub(r'(?m)^SNAPSIG=[0-9a-f]{8}$', 'SNAPSIG=__SIG__', t)
    norm = re.sub(r'ccb-snap-loop-[0-9a-f]{8}', 'ccb-snap-loop-__SIG__', norm)
    new = hashlib.sha256(norm.encode('utf-8')).hexdigest()[:8]
    if new != old:
        t = re.sub(r'(?m)^SNAPSIG=[0-9a-f]{8}$', 'SNAPSIG=' + new, t)
        t = re.sub(r'ccb-snap-loop-[0-9a-f]{8}', 'ccb-snap-loop-' + new, t)
        io.open(p, 'w', encoding='utf-8', newline='\n').write(t)
    return old, new


def main():
    prop = io.open(os.path.join(SRC, 'module.prop'), encoding='utf-8').read()
    ver = re.search(r'^version=(.+)$', prop, re.M).group(1).strip()
    code = re.search(r'^versionCode=(\d+)$', prop, re.M).group(1).strip()
    old, new = resign(SRC)
    if old:
        print('service.sh 指纹 %s -> %s' % (old, new))

    files = []
    for root, dirs, names in os.walk(SRC):
        dirs[:] = [d for d in dirs if d not in SKIP]
        for n in sorted(names):
            if n in SKIP or n.endswith('.py') or n.endswith('.pyc'):
                continue
            full = os.path.join(root, n)
            files.append((os.path.relpath(full, SRC).replace('\\', '/'), full))
    files.sort()

    # 输出目录：CI 里必须落在仓库内（workflow 的 files: dist/*.zip 才取得到），
    # 之前统一写到仓库父目录，Release 建出来是空的、job 却照样报 success。
    # 本地仍输出到上级目录，保持原有习惯。
    if os.environ.get('GITHUB_ACTIONS') == 'true':
        outdir = os.path.join(SRC, 'dist')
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


if __name__ == '__main__':
    main()
