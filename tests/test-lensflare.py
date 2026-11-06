#!/usr/bin/env python3
"""Offline native VS regression; game-owned fixtures are supplied locally, never shipped.
Use --ref for a source tree with patches/reframework.patch applied, --shaders for
VS-{CRC decimal}.dxbc files, and optional --fxc/--wine-prefix for serial FXC checks.
"""
from pathlib import Path
import argparse,hashlib,json,os,subprocess,tempfile
p=argparse.ArgumentParser();p.add_argument('--ref',type=Path,required=True);p.add_argument('--shaders',type=Path,required=True);p.add_argument('--fxc',type=Path);p.add_argument('--wine-prefix',type=Path);p.add_argument('--extra-include',type=Path);a=p.parse_args()
root=Path(__file__).resolve().parents[1];work=root/'tests/work';work.mkdir(exist_ok=True);work=Path(tempfile.mkdtemp(prefix='lensflare-',dir=work))
cmd=['g++','-std=c++17','-O2','-I'+str(a.ref/'src/mods/hdr')]
if a.extra_include:cmd+=['-I'+str(a.extra_include)]
cmd += [str(root/'tests/test_lensflare.cpp'),'-o',str(work/'test')];subprocess.run(cmd,check=True)
golden=json.loads((root/'tests/lensflare-golden.json').read_text());results=[]
env=os.environ.copy();env.update(WINEDEBUG='-all',WINEDLLOVERRIDES='d3dcompiler_47=n');env.pop('DISPLAY',None);env.pop('WAYLAND_DISPLAY',None)
if a.wine_prefix:env['WINEPREFIX']=str(a.wine_prefix)
for shader,hashes in golden.items():
 out=work/shader;subprocess.run([str(work/'test'),str(a.shaders/('VS-'+shader+'.dxbc')),str(out)],check=True)
 for phase,expected in enumerate(hashes):
  f=out/(str(phase)+'.dxbc');assert hashlib.sha256(f.read_bytes()).hexdigest()==expected,(shader,phase,'not mode63-equivalent')
  if a.fxc:
   cmd=['wine64',str(a.fxc),'/nologo','/dumpbin','Z:'+str(f).replace('/','\\')]
   r=subprocess.run(cmd,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=120);text=r.stdout.decode(errors='replace');assert r.returncode==0,text
   assert text.count('sample_c_lz_indexable')==68
   assert 'movc r2.x, cb2[2].x, l(16), l(0)' in text
   assert text.count('l(0.250000, 0.250000, 0.250000, 0.250000)')>=17
   f.with_suffix('.asm').write_text(text)
  results.append({'shader':shader,'phase':phase,'mode63_byte_identical':True,'fxc':bool(a.fxc)})
s=(a.ref/'src/mods/HDRPipeline.cpp').read_text();header=(a.ref/'src/mods/hdr/LensFlareShaderPatch.hpp').read_text();tone=(a.ref/'src/mods/HDRToneCurve.cpp').read_text();temporal=(a.ref/'src/mods/TemporalUpscaler.cpp').read_text()
for forbidden in ['lensflare-uv-mode.txt','flicker_dump','flicker-shaders','last_poll'] :assert forbidden not in s
assert 'variant_count = 8' in header and 'LensFlareStabilizer_Enabled' in tone
assert 'count==1 || count==1024' in s
assert '&& flare_grid' in temporal and 'phase==8' in temporal
assert 'add_jitter(3,' not in temporal and 'add_jitter(4,' not in temporal
assert 'get("LensFlareStabilizer_Enabled").value_or("true")' in tone
assert 'cfg.set("LensFlareStabilizer_Enabled"' in tone
assert not (root/'src/lua/dmc5_lensflare_stability.lua').exists()
(work/'results.json').write_text(json.dumps(results,indent=2));print('PASS: 24 golden-equivalent shaders; config/UI/default, diagnostics removal, bounded logs, FSR/grid fallback wiring, prior jitter fix retained.');print('Evidence:',work)
