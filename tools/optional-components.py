#!/usr/bin/env python3
# MIT, Copyright (c) 2026 noahhhi
"""Opt-in vendor/community DLL fetcher. Never installs or executes downloaded DLLs."""
import argparse, hashlib, importlib.util, json, os, pathlib, re, shutil, subprocess, sys, urllib.error, urllib.parse, urllib.request, zipfile
FSR4_COMMIT='f218a59185f8e48db6670d0e56313b265ce0a3bf'
FSR4_MODULE_SHA='39b73f0e9e77007d5c7d06a6f625a24b13f852ce2ce8fd05390ae63c553f33ca'
P=pathlib.Path
AMD_SHA='c33a287f3048bf02311cae430b6a977500b94ca7b315cd7bff751e6b03e483e3'
AMD_DRIVER='https://drivers.amd.com/drivers/whql-amd-software-adrenalin-edition-26.10.1-win11-c.exe'
SWAPPER_MANIFEST='https://raw.githubusercontent.com/beeradmoore/dlss-swapper-manifest-builder/main/manifest.json'
LICENSES={'amd':'https://www.amd.com/en/legal/eula/amd-software-eula.html','dlss':'https://github.com/NVIDIA/DLSS/blob/main/LICENSE.txt','xess':'https://github.com/intel/xess/blob/main/LICENSE.txt'}
class SafeRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self,req,fp,code,msg,headers,newurl):
        result=super().redirect_request(req,fp,code,msg,headers,newurl)
        if urllib.parse.urlsplit(newurl).scheme!='https':raise RuntimeError('Refusing non-HTTPS redirect')
        if result and urllib.parse.urlsplit(req.full_url).netloc!=urllib.parse.urlsplit(newurl).netloc:result.remove_header('Authorization')
        return result
OPENER=urllib.request.build_opener(SafeRedirect())
def request(url,headers=None):
    parsed=urllib.parse.urlsplit(url)
    if parsed.scheme!='https' or parsed.username or parsed.password:raise RuntimeError('Only credential-free HTTPS sources supported')
    h={'User-Agent':'DMC5-REF-optional-components/1.0'}
    if parsed.netloc=='api.github.com':
        h['Accept']='application/vnd.github+json'
        if os.environ.get('GITHUB_TOKEN'):h['Authorization']='Bearer '+os.environ['GITHUB_TOKEN']
    if headers:h.update(headers)
    try:return OPENER.open(urllib.request.Request(url,headers=h),timeout=90)
    except urllib.error.HTTPError as e:
        if e.code in (403,429) and parsed.netloc=='api.github.com':raise RuntimeError('GitHub API refused/rate limited. Retry later or set GITHUB_TOKEN (never printed).') from None
        raise RuntimeError('HTTP '+str(e.code)+' from '+parsed.netloc) from None

def read_json(url):
    with request(url) as r:return json.load(r)
def api(path):return read_json('https://api.github.com/repos/'+path)
def digest(path,algorithm='sha256'):
    h=hashlib.new(algorithm)
    with path.open('rb') as f:
        for b in iter(lambda:f.read(1024*1024),b''):h.update(b)
    return h.hexdigest()
def download(url,dest,headers=None):
    count=0
    with request(url,headers) as r,dest.open('wb') as f:
        while True:
            b=r.read(1024*1024)
            if not b:break
            count+=len(b)
            if count>256*1024*1024:raise RuntimeError("Download exceeds the safe size limit; retry from the official publisher")
            f.write(b)
    return count

def consent(name,accepted,interactive):
    print(name.upper()+' license: '+LICENSES[name],flush=True)
    if accepted:return
    if interactive:
        with open('/dev/tty','r+') as tty:
            tty.write('Read the license. Type exactly yes to accept '+name.upper()+': ');tty.flush()
            if tty.readline().strip()=='yes':return
    raise RuntimeError('Explicit '+name.upper()+' acceptance required: --accept-'+('amd-eula' if name=='amd' else name+'-license'))

def find_local_amd(game_dir):
    if not game_dir:return None
    game=P(game_dir)
    candidates=[game/'amdxcffx64.dll']
    if len(game.parents)>1:
        candidates.append(game.parents[1]/'compatdata/601150/pfx/drive_c/windows/system32/amdxcffx64.dll')
    for source in candidates:
        try:
            if source.is_file() and source.stat().st_size==85684104 and digest(source)==AMD_SHA:return source
        except OSError:pass
    return None

def choose(a):
    selected=[x for x in ('amd','dlss','xess') if getattr(a,'with_'+('amd_fsr4' if x=='amd' else x)) or a.with_all]
    if selected or not a.interactive:return selected
    found=find_local_amd(a.game_dir)
    print('AMD FSR4: compatible local file found; no download needed.' if found else 'AMD FSR4: required for DirectFSR4; about 43 MiB download, 82 MiB on disk.',flush=True)
    ui=shutil.which('whiptail') or shutil.which('dialog')
    if ui:
        cmd=[ui,'--title','Choose components','--checklist','AMD is required for DirectFSR4. Space toggles a choice.', '18','76','5','1','AMD FSR4 (recommended)','ON','2','NVIDIA DLSS (optional)','OFF','3','Intel XeSS (optional)','OFF']
        with open('/dev/tty','r+') as tty:r=subprocess.run(cmd,stdin=tty,stdout=tty,stderr=subprocess.PIPE,text=True)
        if r.returncode:return []
        raw=r.stderr
    else:
        with open('/dev/tty','r+') as tty:
            tty.write('Choose: 1 AMD FSR4 (recommended), 2 NVIDIA DLSS, 3 Intel XeSS. Space-separated; Enter = 1, 0 = none: ');tty.flush();raw=tty.readline().strip() or '1'
    values=set(raw.replace('"','').split());return [n for k,n in [('1','amd'),('2','dlss'),('3','xess')] if k in values]

def validate_pe(path):
    with path.open('rb') as f:
        head=f.read(4096)
    if len(head)<64 or head[:2]!=b'MZ':raise RuntimeError('Downloaded file is not a PE DLL')
    pos=int.from_bytes(head[60:64],'little')
    if head[pos:pos+4]!=b'PE\0\0' or head[pos+4:pos+6]!=b'\x64\x86':raise RuntimeError('Expected a Windows x64 PE file')

def verify_signature(path,vendor):
    tool=shutil.which('osslsigncode')
    if not tool:
        print('NOTE: osslsigncode absent; Linux uses HTTPS + manifest/Git hashes only, not Authenticode trust validation.',flush=True)
        return 'not-checked (osslsigncode unavailable)'
    command=[tool,'verify','-in',str(path)]
    # Fedora separates object-signing roots from TLS roots. Use the OS trust store, never a downloaded root.
    objtrust=P('/etc/pki/ca-trust/extracted/pem/objsign-ca-bundle.pem')
    if objtrust.is_file():command+=['-CAfile',str(objtrust)]
    p=subprocess.run(command,capture_output=True,text=True)
    text=p.stdout+p.stderr
    company='NVIDIA Corporation' if vendor=='dlss' else 'Intel Corporation'
    valid=any('Subject:' in line and re.search(r'(?:^|[/,])\s*O\s*=\s*"?'+re.escape(company)+r'"?(?:[/,]|$)',line,re.I) for line in text.splitlines())
    if p.returncode or not valid:raise RuntimeError('Publisher signature could not be verified; retry from the official publisher')
    return 'verified with osslsigncode'

def extract_zip(archive,dest):
    with zipfile.ZipFile(archive) as z:
        rows=[v for v in z.infolist() if v.filename.replace('\\','/').split('/')[-1].lower()==dest.name.lower()]
        if len(rows)!=1 or rows[0].file_size>256*1024*1024:raise RuntimeError('Downloaded package does not contain exactly one supported DLL')
        with z.open(rows[0]) as source,dest.open('wb') as out:shutil.copyfileobj(source,out)

def select_entry(items,version):
    good=[v for v in items if not v.get('is_dev_file',False)]
    if version!='latest':good=[v for v in good if v['version']==version]
    if not good:raise RuntimeError('Requested non-development version not in community manifest')
    return max(good,key=lambda v:tuple(int(x) for x in re.findall(r'\d+',v['version'])))

def community(dest,vendor,version):
    if vendor not in ('dlss','xess'):raise RuntimeError('AMD community versions are not compatible with this pinned shim')
    manifest_url=SWAPPER_MANIFEST
    manifest=read_json(manifest_url);entry=select_entry(manifest[vendor],version)
    url=entry['download_url'];u=urllib.parse.urlsplit(url)
    allowed={'dlss-swapper-downloads.beeradmoore.com','github.com'}
    if u.hostname not in allowed or (u.hostname=='github.com' and not u.path.startswith('/beeradmoore/dlss-archive/')):raise RuntimeError('Community manifest points outside its approved hosting')
    if not re.fullmatch('[0-9a-fA-F]{32}',entry.get('md5_hash','')) or not re.fullmatch('[0-9a-fA-F]{32}',entry.get('zip_md5_hash','')):raise RuntimeError('Community entry lacks required archive and DLL hashes')
    print('DLSS Swapper community download: '+entry['version']+'; '+str(round(entry['zip_file_size']/1048576,1))+' MiB.',flush=True)
    packed=dest.parent/('community-'+vendor+'.zip');count=download(url,packed)
    if digest(packed,'md5').upper()!=entry['zip_md5_hash'].upper() or packed.stat().st_size!=entry['zip_file_size']:raise RuntimeError('Community archive hash/size mismatch')
    extract_zip(packed,dest)
    if digest(dest,'md5').upper()!=entry['md5_hash'].upper() or dest.stat().st_size!=entry['file_size']:raise RuntimeError('Community DLL hash/size mismatch')
    packed.unlink()
    return {'source_url':url,'version':entry['version'],'download_bytes':count,'manifest_url':manifest_url,'manifest_entry':entry,'method':'community-manifest','sha256':digest(dest)}

def official_sdk(dest,vendor,tag):
    repo='NVIDIA/DLSS' if vendor=='dlss' else 'intel/xess'
    if tag=='latest':
        try:tag=api(repo+'/releases/latest')['tag_name']
        except RuntimeError as e:
            if 'HTTP 404' not in str(e):raise
            tag='main'
    commit=api(repo+'/commits/'+urllib.parse.quote(tag,safe=''))['sha']
    filename='lib/Windows_x86_64/rel/nvngx_dlss.dll' if vendor=='dlss' else 'bin/libxess.dll'
    blob=api(repo+'/contents/'+filename+'?ref='+commit)
    url='https://raw.githubusercontent.com/'+repo+'/'+commit+'/'+filename
    count=download(url,dest)
    h=hashlib.sha1();h.update(b'blob '+str(dest.stat().st_size).encode()+b'\0')
    with dest.open('rb') as f:
        for b in iter(lambda:f.read(1024*1024),b''):h.update(b)
    if h.hexdigest()!=blob['sha']:raise RuntimeError('Official Git blob integrity check failed')
    return {'source_url':url,'version':tag,'commit':commit,'sha256':digest(dest),'git_blob_sha1':h.hexdigest(),'download_bytes':count,'method':'official-github'}

def amd_driver(dest,game_dir=None):
    # Reuse the exact upstream BSD-3-Clause implementation; no custom Range decoder.
    module_path=P(__file__).resolve().with_name('fsr4_dll.py')
    if digest(module_path)!=FSR4_MODULE_SHA:raise RuntimeError('Pinned FSR4Injector module checksum mismatch')
    spec=importlib.util.spec_from_file_location('pinned_fsr4_dll',module_path)
    module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
    meta={'source_url':AMD_DRIVER,'version':'Adrenalin 26.10.1 / FSR 4.1.2','file_version':'2.4.0.4370','sha256':AMD_SHA,'expected_sha256':AMD_SHA,'recipe_commit':FSR4_COMMIT,'recipe_sha256':FSR4_MODULE_SHA,'recipe_url':'https://github.com/Rayekkk/FSR4Injector/blob/'+FSR4_COMMIT+'/fsr4_dll.py'}
    source=find_local_amd(game_dir)
    if source:
        shutil.copyfile(source,dest)
        print('Using the compatible AMD FSR4 file already on this computer; no download.',flush=True)
        return dict(meta,method='verified-local-copy',source_url=source.resolve().as_uri(),download_bytes=0)
    print('Downloading AMD FSR4 4.1.2 from AMD: about 43 MiB; 82 MiB on disk. The driver installer will NOT run.',flush=True)
    counter=[0]
    class Counted:
        def __init__(self,response):self.response=response;self.status=response.status
        def __enter__(self):return self
        def __exit__(self,*exc):self.response.close()
        def read(self,n):
            data=self.response.read(n);counter[0]+=len(data);return data
    module.fetch(str(dest),opener=lambda recipe:Counted(module._open(recipe)))
    if digest(dest)!=AMD_SHA:raise RuntimeError('AMD SHA256 mismatch after upstream fetch')
    return dict(meta,method='FSR4Injector-pinned-recipe',download_bytes=counter[0])

def run(a):
    target=P(a.output).resolve();target.mkdir(parents=True,exist_ok=True)
    if list(target.iterdir()):raise RuntimeError('Output directory must start empty')
    a.owns_output=True
    selected=choose(a);rows=[]
    for vendor in selected:
        if a.dry_run:
            print('Dry-run optional component: '+vendor+'; license '+LICENSES[vendor]+'; no optional download or installation.',flush=True)
            continue
        if vendor!='amd' and a.component_source=='swapper':print('Source: DLSS Swapper trusted download catalog, not NVIDIA/Intel. Both the download and DLL are checked.',flush=True)
        if vendor!='amd' or not find_local_amd(a.game_dir):
            if vendor=='amd':print('AMD FSR4 download: about 43 MiB; 82 MiB on disk.',flush=True)
            consent(vendor,a.accept_eula or getattr(a,'accept_'+('amd_eula' if vendor=='amd' else vendor+'_license')),a.interactive)
        dest=target/({'amd':'amdxcffx64.dll','dlss':'nvngx_dlss.dll','xess':'libxess.dll'}[vendor])
        if vendor=='amd':
            meta=amd_driver(dest,a.game_dir)
        else:
            tag=a.dlss_tag if vendor=='dlss' else a.xess_tag
            meta=community(dest,vendor,tag) if a.component_source=='swapper' else official_sdk(dest,vendor,tag)
            meta['signature']=verify_signature(dest,vendor)
        validate_pe(dest);rows.append({'path':dest.name,'license_url':LICENSES[vendor],**meta})
    if any(v in selected for v in ('dlss','xess')):print('IMPORTANT: PDPerfPlugin.dll is NOT downloaded. REF DLSS/XeSS require a compatible user-supplied PDPerfPlugin. Missing backends are safely reported.',flush=True)
    (target/'components.json').write_text(json.dumps(rows,indent=2)+'\n')
    for row in rows:print(row['path']+': '+row['version']+'; downloaded '+str(round(row['download_bytes']/1048576,1))+' MiB',flush=True)

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--output',required=True);p.add_argument('--interactive',action='store_true')
    for name in ('with-amd-fsr4','with-dlss','with-xess','with-all','accept-amd-eula','accept-dlss-license','accept-xess-license','accept-eula','dry-run'):p.add_argument('--'+name,action='store_true')
    p.add_argument('--game-dir');p.add_argument('--component-source',choices=['official','swapper'],default='official');p.add_argument('--dlss-tag',default='latest');p.add_argument('--xess-tag',default='latest')
    args=p.parse_args()
    try:run(args)
    except Exception as e:
        target=P(args.output)
        if getattr(args,'owns_output',False) and target.is_dir():
            for file in target.iterdir():
                if file.is_file():file.unlink()
        print('Optional download failed: '+str(e)+'\nNo game files were changed. Check your connection and retry. If verification fails, do not use the file; retry later or obtain the supported DLL from its official publisher. AMD requires FSR4 4.1.2 (Adrenalin 26.10.1); other versions are not supported.',file=sys.stderr);sys.exit(1)
