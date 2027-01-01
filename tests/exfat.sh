#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Default small fixture. LARGE=1 exercises ZIP64 with ~5.3 GB of synthetic data.
python3 - <<'PY'
import os, pathlib, plistlib, shutil, subprocess as sp, tempfile
from pathlib import Path
base=Path.cwd();large=os.environ.get('LARGE')=='1'
assert shutil.disk_usage('/private/tmp').free > (40 if large else 3)*1024**3
root=Path(tempfile.mkdtemp(prefix='AgentPort-ExFAT.',dir='/private/tmp'))
assert root.resolve()==root and root.parent==Path('/private/tmp')
mount=root/'mount'; image=root/'isolated.dmg'
def plist(*args):return plistlib.loads(sp.check_output(args))
def ours():
    return any(Path(i['image-path']).resolve()==image and any(e.get('mount-point')==str(mount) for e in i['system-entities']) for i in plist('hdiutil','info','-plist')['images'])
def detach():
    assert ours() and mount.resolve()==mount and mount.is_mount()
    sp.run(['hdiutil','detach',str(mount)],check=True)
def attach():
    mount.mkdir(exist_ok=True)
    sp.run(['hdiutil','attach','-nobrowse','-noautoopen','-mountpoint',str(mount),str(image)],check=True)
    v=plist('diskutil','info','-plist',str(mount))
    assert ours() and v['VolumeName']=='AP195B' and v['FilesystemType'].lower()=='exfat' and mount.is_mount()
    print('TEST IMAGE',v['FilesystemType'],v['TotalSize'],'bytes',flush=True)
def run(mode):
    env=dict(PATH='/usr/bin:/bin',HOME=str(root/'home'),CFFIXED_USER_HOME=str(root/'home'),TMPDIR=str(root/'tmp'))
    sp.run(['sandbox-exec','-D','REAL_HOME='+str(Path.home()),'-D','TEST_ROOT='+str(root),'-f',str(base/'tests/isolated.sb'),str(root/'Checks'),mode],env=env,cwd=root,check=True)
try:
    for name in ['home','tmp']:(root/name).mkdir()
    modules='Archive Engine Versions Inventory Transfer Delivery Portable LocalGuard Library'.split()
    sp.run(['swiftc','-O','-DTEST_FIXTURES','-swift-version','5',*['src/'+n+'.swift' for n in modules],'tests/ExFAT.swift','-o',str(root/'Checks')],check=True)
    sp.run(['hdiutil','create','-size','6400m' if large else '512m','-fs','ExFAT','-layout','MBRSPUD','-volname','AP195B','-type','UDIF',str(image)],check=True)
    attach();run('large' if large else 'small');detach();attach();run('restore')
finally:
    if mount.is_mount():detach()
    assert root.resolve()==root and mount.resolve()==mount and not mount.is_mount() and not ours()
    shutil.rmtree(root)
print('ALL EXFAT CHECKS PASSED; temporary image detached and removed')
PY
