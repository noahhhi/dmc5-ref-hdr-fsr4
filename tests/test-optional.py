#!/usr/bin/env python3
"""Offline optional-component/transaction tests using separately obtained vendor DLLs.

No game launch, vendor-DLL download, or real license acceptance is performed.
The initial real signature checks may contact certificate revocation servers.
Its fixture archive replaces network operations only, and is never a release asset.
"""
from pathlib import Path
import argparse, contextlib, hashlib, importlib.util, io, json, os, shutil, subprocess, tempfile, urllib.error, urllib.request, zipfile
p=argparse.ArgumentParser();p.add_argument('--pwsh',required=True);p.add_argument('--amd',type=Path,required=True);p.add_argument('--nvintel',type=Path,required=True);a=p.parse_args()
root=Path(__file__).resolve().parents[1]
work=Path(tempfile.mkdtemp(prefix='optional-',dir=root/'tests/work'));results=[]
def passed(name):results.append(name);print('PASS '+name,flush=True)
def load(path):
    spec=importlib.util.spec_from_file_location(path.stem,path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m
m=load(root/'tools/optional-components.py')
rows=json.loads((a.amd/'components.json').read_text())+json.loads((a.nvintel/'components.json').read_text())
byname={v['path']:v for v in rows}
source={v['source_url']:str((a.amd if v['path']=='amdxcffx64.dll' else a.nvintel)/v['path']) for v in rows}
for row in rows:
    file=Path(source[row['source_url']]);assert m.digest(file)==row['sha256'];m.validate_pe(file)
passed('real vendor fixtures: SHA256 and x64 PE validated')
# Actual Linux signature verification, when a verifier is present.
for vendor,name in [('dlss','nvngx_dlss.dll'),('xess','libxess.dll')]:
    status=m.verify_signature(a.nvintel/name,vendor);passed(vendor+' '+status)
# Local AMD copy uses the original implementation and must never access the network.
local=work/'local';local.mkdir();shutil.copyfile(a.amd/'amdxcffx64.dll',local/'amdxcffx64.dll')
out=work/'amd-copy';out.mkdir();meta=m.amd_driver(out/'amdxcffx64.dll',str(local));assert meta['download_bytes']==0 and meta['sha256']==m.AMD_SHA
passed('Python exact-hash local AMD copy; zero download')
# Token host boundary and hostile cross-host redirect.
class FakeOpen:
    def __init__(self):self.requests=[]
    def open(self,req,timeout):self.requests.append(req);return io.BytesIO(b'{}')
fake=FakeOpen();original=m.OPENER;m.OPENER=fake
oldtoken=os.environ.get('GITHUB_TOKEN');os.environ['GITHUB_TOKEN']='TEST_SECRET_NEVER_PRINTED'
try:
    m.request('https://api.github.com/repos/example/repo');m.request('https://raw.githubusercontent.com/example/repo/main/file')
    assert fake.requests[0].get_header('Authorization')=='Bearer TEST_SECRET_NEVER_PRINTED'
    assert fake.requests[1].get_header('Authorization') is None
    redirected=m.SafeRedirect().redirect_request(fake.requests[0],None,302,'Found',{},'https://unrelated.invalid/file')
    assert redirected.get_header('Authorization') is None
    try:m.SafeRedirect().redirect_request(fake.requests[0],None,302,'Found',{},'http://unrelated.invalid/file');raise AssertionError()
    except RuntimeError:pass
finally:
    m.OPENER=original
    if oldtoken is None:os.environ.pop('GITHUB_TOKEN')
    else:os.environ['GITHUB_TOKEN']=oldtoken
passed('GitHub token remains API-host-only; HTTPS downgrade refused')
class Limited:
    def open(self,req,timeout):raise urllib.error.HTTPError(req.full_url,429,'limited',{},None)
m.OPENER=Limited()
try:
    try:m.request('https://api.github.com/repos/example/repo');raise AssertionError()
    except RuntimeError as e:assert 'GITHUB_TOKEN' in str(e) and 'rate limited' in str(e)
finally:m.OPENER=original
passed('API rate limiting gives actionable error')
# Community archive + DLL hashes must BOTH be checked.
community=work/'community';community.mkdir();vendor=a.nvintel/'nvngx_dlss.dll';packed=community/'source.zip'
with zipfile.ZipFile(packed,'w',zipfile.ZIP_STORED) as z:z.write(vendor,'nvngx_dlss.dll')
entry={'version':'1.0.0','is_dev_file':False,'download_url':'https://dlss-swapper-downloads.beeradmoore.com/test.zip','file_size':vendor.stat().st_size,'zip_file_size':packed.stat().st_size,'md5_hash':m.digest(vendor,'md5'),'zip_md5_hash':m.digest(packed,'md5')}
original_json=m.read_json;original_download=m.download
m.read_json=lambda url:{'dlss':[entry]}
def fixture_download(url,dest,headers=None):shutil.copyfile(packed,dest);return dest.stat().st_size
m.download=fixture_download
try:
    for field in ('zip_md5_hash','md5_hash'):
        saved=entry[field];entry[field]='0'*32
        try:m.community(community/'nvngx_dlss.dll','dlss','latest');raise AssertionError('hash mismatch accepted')
        except RuntimeError as e:assert 'hash' in str(e).lower()
        entry[field]=saved
        for name in ('community-dlss.zip','nvngx_dlss.dll'):(community/name).unlink(missing_ok=True)
    entry['download_url']='https://github.com/user/repo/issues/attachments/payload.zip'
    try:m.community(community/'nvngx_dlss.dll','dlss','latest');raise AssertionError('issue attachment accepted')
    except RuntimeError:pass
finally:m.read_json=original_json;m.download=original_download
passed('community ZIP hash, DLL hash, and issue attachment rejection')
# Keep any pre-existing output untouched when a helper is invoked incorrectly.
protected=work/'protected';protected.mkdir();(protected/'user.txt').write_text('keep')
r=subprocess.run(['python3','-I',str(root/'tools/optional-components.py'),'--output',str(protected)],capture_output=True,text=True)
assert r.returncode and (protected/'user.txt').read_text()=='keep';passed('existing output is not deleted on refusal')
# Construct network-free helpers; the installer still checks every archive and DLL hash.
fixture_meta={k:dict(v,method='test-fixture-no-network',download_bytes=0) for k,v in byname.items()}
py_overrides='''
_FIXTURE_SOURCES = SOURCE_JSON
_FIXTURE_META = META_JSON
def download(url,dest,headers=None):
    if url not in _FIXTURE_SOURCES:raise RuntimeError('unexpected network request in offline test')
    shutil.copyfile(_FIXTURE_SOURCES[url],dest);return dest.stat().st_size
def api(path):
    row=_FIXTURE_META['nvngx_dlss.dll' if path.startswith('NVIDIA/') else 'libxess.dll']
    if path.endswith('/releases/latest'):return {'tag_name':row['version']}
    if '/commits/' in path:return {'sha':row['commit']}
    if '/contents/' in path:return {'sha':row['git_blob_sha1']}
    raise RuntimeError('unexpected API request in offline test')
def verify_signature(path,vendor):return 'offline fixture; publisher signature checked separately'
_original_amd=amd_driver
def amd_driver(dest,game_dir=None):
    if find_local_amd(game_dir):return _original_amd(dest,game_dir)
    row=_FIXTURE_META['amdxcffx64.dll'];shutil.copyfile(_FIXTURE_SOURCES[row['source_url']],dest);return row.copy()
'''.replace('SOURCE_JSON',repr(source)).replace('META_JSON',repr(fixture_meta))
py=(root/'tools/optional-components.py').read_text().replace("if __name__=='__main__':",py_overrides+"\nif __name__=='__main__':")
def psquote(value):return "'"+value.replace("'","''")+"'"
ps_overrides='''
$FixtureSources = ConvertFrom-Json SOURCE_JSON
$FixtureMeta = ConvertFrom-Json META_JSON
function Get-ComponentFile([string]$Url,[string]$Dest) {
    $prop=$FixtureSources.PSObject.Properties[$Url]
    if (-not $prop) { throw 'Unexpected network request in offline test.' }
    [IO.File]::Copy([string]$prop.Value,$Dest,$true)
    return (Get-Item -LiteralPath $Dest).Length
}
function Get-ComponentJson([string]$Url) {
    $row=if($Url.Contains('/NVIDIA/')){$FixtureMeta.'nvngx_dlss.dll'}else{$FixtureMeta.'libxess.dll'}
    if($Url.EndsWith('/releases/latest')){return [PSCustomObject]@{tag_name=$row.version}}
    if($Url.Contains('/commits/')){return [PSCustomObject]@{sha=$row.commit}}
    if($Url.Contains('/contents/')){return [PSCustomObject]@{sha=$row.git_blob_sha1}}
    throw 'Unexpected API request in offline test.'
}
function Test-ComponentSignature([string]$Path,[string]$Vendor) { return 'offline fixture; publisher signature checked separately' }
function Get-AmdComponent([string]$Dest) {
    # Test source only; real local-copy behavior is exercised separately.
    $row=$FixtureMeta.'amdxcffx64.dll';$null=Get-ComponentFile $row.source_url $Dest
    $result=@{};foreach($prop in $row.PSObject.Properties){$result[$prop.Name]=$prop.Value};return $result
}
'''.replace('SOURCE_JSON',psquote(json.dumps(source))).replace('META_JSON',psquote(json.dumps(fixture_meta)))
ps=(root/'tools/optional-components.ps1').read_text().replace('try { Invoke-OptionalComponents }',ps_overrides+'\ntry { Invoke-OptionalComponents }')
archive=root/'release/dist/dmc5-ref-hdr-fsr4-v1.1.0.zip'
with zipfile.ZipFile(archive) as z:files={n:z.read(n) for n in z.namelist()}
files['TOOLS/optional-components.py']=py.encode();files['TOOLS/optional-components.ps1']=ps.encode();files.pop('SHA256SUMS')
files['SHA256SUMS']=''.join(hashlib.sha256(v).hexdigest()+'  '+k+'\n' for k,v in sorted(files.items())).encode()
archive=work/'offline-fixture.zip'
with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED) as z:
    for k,v in files.items():z.writestr(k,v)
sha=m.digest(archive)
def snapshot(game):return {x.relative_to(game).as_posix():m.digest(x) for x in game.rglob('*') if x.is_file() and not any(v.startswith('.dmc5-ref-hdr-') for v in x.relative_to(game).parts)}
def run(platform,game,*args,fail=False):
    cmd=['bash',str(root/'install.sh'),'--non-interactive','--game-dir',str(game),'--archive-url',archive.as_uri(),'--sha256',sha] if platform=='bash' else [a.pwsh,'-NoProfile','-File',str(root/'install.ps1'),'-NonInteractive','-GameDir',str(game),'-ArchiveUrl',archive.as_uri(),'-Sha256',sha]
    cmd+=list(args);r=subprocess.run(cmd,capture_output=True,text=True,stdin=subprocess.DEVNULL)
    with (work/'commands.log').open('a') as f:f.write(json.dumps(cmd)+'\n'+r.stdout+r.stderr+'\n')
    assert (r.returncode!=0)==fail,r.stdout+r.stderr
    return r
for platform in ('bash','pwsh'):
    game=work/(platform+' game');game.mkdir();(game/'DevilMayCry5.exe').write_bytes(b'mock, never run');(game/'dinput8.dll').write_bytes(b'old ref');(game/'user-save').write_bytes(b'keep')
    for name in byname:(game/name).write_bytes(('old '+name).encode())
    before=snapshot(game)
    flags=['--with-all','--accept-eula'] if platform=='bash' else ['-WithAll','-AcceptEula']
    dry='--dry-run' if platform=='bash' else '-DryRun';uninstall='--uninstall' if platform=='bash' else '-Uninstall'
    run(platform,game,flags[0],fail=True);assert snapshot(game)==before;passed(platform+' refuses missing license consent before mutation')
    run(platform,game,flags[0],dry);assert snapshot(game)==before;passed(platform+' selected dry-run avoids optional downloads')
    run(platform,game,*flags)
    installed=snapshot(game)
    for name,row in byname.items():assert installed[name]==row['sha256']
    backup=sorted(game.glob('.dmc5-ref-hdr-backup-*'))[-1]
    records=json.loads((backup/'manifest.json').read_text());components=[r for r in records if 'component' in r]
    assert len(components)==3 and all(r['component']['source_url'].startswith('https://') and r['component']['version'] and r['component']['sha256']==byname[r['path']]['sha256'] for r in components)
    assert not (game/'TOOLS').exists();passed(platform+' three components installed in one transaction with version/source/hash records')
    for line in (game/'SHA256SUMS').read_text().splitlines():
        file_sha,name=line.split('  ',1);assert m.digest(game/name)==file_sha
    passed(platform+' installed checksum inventory matches every installed file')
    run(platform,game,uninstall);assert snapshot(game)==before;passed(platform+' optional uninstall restores all original DLLs exactly')
    for name in byname:(game/name).unlink()
    clean=snapshot(game);run(platform,game,*flags);run(platform,game,uninstall);assert snapshot(game)==clean;passed(platform+' optional uninstall removes newly added DLLs')
    # Fail partway through optional writes, after core and AMD were written.
    for name in byname:(game/name).write_bytes(('rollback old '+name).encode())
    readonly=game/'libxess.dll';readonly.chmod(0o444);old=snapshot(game)
    try:run(platform,game,*flags,fail=True);assert snapshot(game)==old
    finally:readonly.chmod(0o644)
    passed(platform+' partial optional write failure rolls back core and all DLLs')
    # Native PS AMD local copy: original helper, no Python downloader or EULA prompt.
    if platform=='pwsh':
        localout=work/'ps-local-amd'
        cmd=[a.pwsh,'-NoProfile','-File',str(root/'tools/optional-components.ps1'),'-OutputDir',str(localout),'-GameDir',str(local),'-WithAmdFsr4']
        r=subprocess.run(cmd,capture_output=True,text=True,stdin=subprocess.DEVNULL);assert r.returncode==0,r.stdout+r.stderr
        meta=json.loads((localout/'components.json').read_text())[0];assert meta['method']=='verified-local-copy' and meta['download_bytes']==0
        passed('PowerShell native local AMD copy; no Python or download required')

# Interactive defaults, including the numbered fallback and native PS prompt.
class Tty:
    def __enter__(self):return self
    def __exit__(self,*args):pass
    def write(self,text):pass
    def flush(self):pass
    def readline(self):return '\n'
old_which=m.shutil.which
m.open=lambda *args,**kwargs:Tty()
m.shutil.which=lambda name:None
choice=argparse.Namespace(with_amd_fsr4=False,with_dlss=False,with_xess=False,with_all=False,interactive=True,game_dir=str(local))
try:assert m.choose(choice)==['amd']
finally:del m.open;m.shutil.which=old_which
passed('Linux numbered menu defaults to AMD only')
menuout=work/'ps-menu-amd'
command="function global:Read-Host { param([string]$Prompt) ''; }; & "+psquote(str(root/'tools/optional-components.ps1'))+' -OutputDir '+psquote(str(menuout))+' -GameDir '+psquote(str(local))+' -Interactive'
r=subprocess.run([a.pwsh,'-NoProfile','-Command',command],capture_output=True,text=True);assert r.returncode==0,r.stdout+r.stderr
assert [v['path'] for v in json.loads((menuout/'components.json').read_text())]==['amdxcffx64.dll']
passed('PowerShell menu defaults to AMD only and reuses local file without consent prompt')
# Windows Authenticode policy logic is mocked; this is NOT a Windows runtime test.
policy=(root/'tools/optional-components.ps1').read_text().split('try { Invoke-OptionalComponents }')[0]+r"""
$null=Test-ComponentSignature $env:DMC5_TEST_NV dlss
$null=Test-ComponentSignature $env:DMC5_TEST_XESS xess
$OnWindows=$true
$script:CertStatus='Valid'
function Get-AuthenticodeSignature { param([string]$LiteralPath); [PSCustomObject]@{Status=$script:CertStatus;SignerCertificate=[PSCustomObject]@{Subject=$script:CertSubject}} }
foreach($vendor in @('dlss','xess')) {
    $company=if($vendor -eq 'dlss'){'NVIDIA Corporation'}else{'Intel Corporation'}
    $script:CertSubject='CN='+$company+',O='+$company+',C=US'
    $null=Test-ComponentSignature 'unused' $vendor
    $script:CertSubject='CN='+$company+',O=Not '+$company+',C=US'
    $refused=$false;try{$null=Test-ComponentSignature 'unused' $vendor}catch{$refused=$true};if(-not $refused){throw 'Wrong organization accepted'}
    $script:CertSubject='CN='+$company+',O='+$company+',C=US';$script:CertStatus='NotTrusted'
    $refused=$false;try{$null=Test-ComponentSignature 'unused' $vendor}catch{$refused=$true};if(-not $refused){throw 'Untrusted signature accepted'}
    $script:CertStatus='Valid'
}
"""
policyfile=work/'signature-policy.ps1';policyfile.write_text(policy)
policy_env=dict(os.environ,DMC5_TEST_NV=str(a.nvintel/'nvngx_dlss.dll'),DMC5_TEST_XESS=str(a.nvintel/'libxess.dll'))
r=subprocess.run([a.pwsh,'-NoProfile','-File',str(policyfile),'-OutputDir',str(work/'unused')],capture_output=True,text=True,env=policy_env);assert r.returncode==0,r.stdout+r.stderr
passed('PowerShell real Linux signatures + mocked Windows rejection of wrong company and invalid trust')

(work/'results.json').write_text(json.dumps(results,indent=2)+'\n')
print('Evidence directory: '+str(work))
# Keep small logs only; licensed test DLLs and modified fixture ZIP are temporary.
for child in work.iterdir():
    if child.is_dir():shutil.rmtree(child)
    elif child.name not in ('commands.log','results.json'):child.unlink()
