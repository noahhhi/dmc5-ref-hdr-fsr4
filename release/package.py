#!/usr/bin/env python3
"""Build reproducible local release assets. Never creates a repository or uploads."""
from pathlib import Path
import argparse, hashlib, io, json, re, zipfile
root = Path(__file__).resolve().parents[1]
p = argparse.ArgumentParser()
p.add_argument('--version', default='v1.1.0')
p.add_argument('--payload', type=Path, default=root/'release/payload')
a = p.parse_args()
if not re.fullmatch(r'v\d+\.\d+\.\d+(?:-[A-Za-z0-9.-]+)?', a.version): p.error('Invalid version')
files = {}
required = ['dinput8.dll','amd_fidelityfx_dx12.dll','amd_fidelityfx_upscaler_dx12.dll','amdxc64.dll','reframework/hdr_tone_curve.ini']
manifest = json.loads((root/'release/binaries.json').read_text())
for name in required:
    data = (a.payload/name).read_bytes()
    if hashlib.sha256(data).hexdigest() != manifest[name]['sha256']:
        raise SystemExit('Input does not match reviewed manifest: '+name)
    files[name] = data
files['README_INSTALL.txt'] = (root/'release/README_INSTALL.txt').read_bytes()
files['LICENSES/Project-MITNC-1.0.txt'] = (root/'LICENSE').read_bytes()
for folder, prefix in [(root/'LICENSES','LICENSES'),(root/'src/shim','LICENSES/FSR4Injector-source')]:
    for path in sorted(folder.rglob('*')):
        if path.is_file() and not path.is_symlink(): files[prefix+'/'+path.relative_to(folder).as_posix()] = path.read_bytes()
for name in ('optional-components.py','optional-components.ps1','fsr4_dll.py'):
    files['TOOLS/'+name] = (root/'tools'/name).read_bytes()
files['SHA256SUMS'] = ''.join(hashlib.sha256(data).hexdigest()+'  '+name+'\n' for name,data in sorted(files.items())).encode()
out = root/'release/dist';out.mkdir(exist_ok=True)
archive = out/('dmc5-ref-hdr-fsr4-'+a.version+'.zip')
with zipfile.ZipFile(archive,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z:
    for name,data in sorted(files.items()):
        info=zipfile.ZipInfo(name,(2026,1,1,0,0,0));info.compress_type=zipfile.ZIP_DEFLATED
        info.external_attr=0o100644<<16
        z.writestr(info,data)
sha=hashlib.sha256(archive.read_bytes()).hexdigest()
(out/'SHA256SUMS').write_text(sha+'  '+archive.name+'\n')
for name in ['install.sh','install.ps1']:
    path=root/name;s=path.read_text()
    if name.endswith('.sh'):
        s=re.sub(r'^SHA256=\S+$','SHA256='+sha,s,flags=re.M)
        s=re.sub(r'^VERSION=\S+$','VERSION='+a.version,s,flags=re.M)
    else:
        s=re.sub(r"^\$PinnedSha256 = '[^']+'$", "$PinnedSha256 = '"+sha+"'",s,flags=re.M)
        s=re.sub(r"^\$Version = '[^']+'$", "$Version = '"+a.version+"'",s,flags=re.M)
    path.write_text(s)
print(sha+'  '+str(archive))
