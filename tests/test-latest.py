#!/usr/bin/env python3
"""Network-free latest-release manifest tests for both installers."""
from pathlib import Path
import argparse,hashlib,json,os,subprocess,tempfile
p=argparse.ArgumentParser();p.add_argument('--pwsh',required=True);a=p.parse_args();root=Path(__file__).resolve().parents[1]
work=Path(tempfile.mkdtemp(prefix='latest-',dir=root/'tests/work'));game=work/'mock game';game.mkdir();(game/'DevilMayCry5.exe').write_bytes(b'mock, never executed')
archive=root/'release/dist/dmc5-ref-hdr-fsr4-v1.1.0.zip';sums=work/'SHA256SUMS';valid=hashlib.sha256(archive.read_bytes()).hexdigest()+'  '+archive.name+'\n';sums.write_text(valid)
bin=work/'bin';bin.mkdir();curl=bin/'curl';curl.write_text('''#!/usr/bin/env python3
import os,sys,shutil
from pathlib import Path
args=sys.argv[1:]
url=next(x for x in args if x.startswith('https://'))
if url.endswith('/releases/latest/download/SHA256SUMS'):sys.stdout.write(Path(os.environ['TEST_SUMS']).read_text())
elif url.endswith('/releases/download/v1.1.0/dmc5-ref-hdr-fsr4-v1.1.0.zip'):shutil.copyfile(os.environ['TEST_ZIP'],args[args.index('-o')+1])
else:raise SystemExit('Unexpected network '+url)
''');curl.chmod(0o755)
env=os.environ.copy();env.update(TEST_SUMS=str(sums),TEST_ZIP=str(archive));env['PATH']=str(bin)+os.pathsep+env['PATH']
ps=work/'run.ps1';ps.write_text('''param([string]$Installer,[string]$Game)
function global:Invoke-WebRequest {
 param([string]$Uri,[string]$OutFile,[switch]$UseBasicParsing)
 if($Uri.EndsWith('/releases/latest/download/SHA256SUMS')) {
  return [PSCustomObject]@{Content=[IO.File]::ReadAllBytes($env:TEST_SUMS)}
 }
 if($Uri.EndsWith('/releases/download/v1.1.0/dmc5-ref-hdr-fsr4-v1.1.0.zip')) {
  [IO.File]::Copy($env:TEST_ZIP,$OutFile);return
 }
 throw "Unexpected network $Uri"
}
& $Installer -GameDir $Game -NonInteractive -DryRun
''')
results=[]
for platform in ['bash','pwsh']:
 for name,content,success in [('valid',valid,True),('ambiguous',valid+valid,False),('wrong-hash','0'*64+'  '+archive.name+'\n',False)]:
  sums.write_text(content)
  cmd=['bash',str(root/'install.sh'),'--game-dir',str(game),'--non-interactive','--dry-run'] if platform=='bash' else [a.pwsh,'-NoProfile','-File',str(ps),'-Installer',str(root/'install.ps1'),'-Game',str(game)]
  r=subprocess.run(cmd,env=env,capture_output=True,text=True);assert (r.returncode==0)==success,(platform,name,r.stdout,r.stderr)
  assert sorted(x.name for x in game.iterdir())==['DevilMayCry5.exe']
  if success:assert 'Latest release: v1.1.0' in r.stdout
  results.append(platform+': latest '+name+' passed');print(results[-1])
(work/'results.json').write_text(json.dumps(results,indent=2));print('Evidence:',work)
