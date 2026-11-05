#!/usr/bin/env python3
"""Local-only integration tests. No Steam/game launch and no network needed."""
from pathlib import Path
import argparse, hashlib, json, os, shutil, subprocess, tempfile, zipfile
p=argparse.ArgumentParser();p.add_argument('--pwsh',required=True);a=p.parse_args()
root=Path(__file__).resolve().parents[1]
work=root/'tests/work';work.mkdir(exist_ok=True)
work=Path(tempfile.mkdtemp(prefix='run-',dir=work))
archive=root/'release/dist/dmc5-ref-hdr-fsr4-v1.0.0.zip'
sha=hashlib.sha256(archive.read_bytes()).hexdigest()
results=[]

def snapshot(game):
    return {x.relative_to(game).as_posix():hashlib.sha256(x.read_bytes()).hexdigest() for x in game.rglob('*') if x.is_file() and not any(v.startswith('.dmc5-ref-hdr-') for v in x.relative_to(game).parts)}

def run(platform,game,*args,expected=0,env=None,extra=None):
    if platform=='bash':
        cmd=['bash',str(root/'install.sh')]
        if game is not None:cmd+=['--game-dir',str(game)]
        cmd+=['--archive-url',archive.as_uri(),'--sha256',sha]
    else:
        cmd=[a.pwsh,'-NoProfile','-File',str(root/'install.ps1'),'-NonInteractive']
        if game is not None:cmd+=['-GameDir',str(game)]
        cmd+=['-ArchiveUrl',archive.as_uri(),'-Sha256',sha]
    cmd+=list(args)
    if extra:cmd+=extra
    proc=subprocess.run(cmd,text=True,capture_output=True,env=env,stdin=subprocess.DEVNULL)
    with (work/'commands.log').open('a') as log:log.write(json.dumps(cmd)+'\n'+proc.stdout+proc.stderr+'\n')
    if (proc.returncode==0)!=(expected==0):raise AssertionError(str(cmd)+'\n'+proc.stdout+proc.stderr)
    return proc.stdout+proc.stderr

for platform in ('bash','pwsh'):
    game=work/(platform+' game');game.mkdir(exist_ok=True)
    (game/'DevilMayCry5.exe').write_bytes(b'mock game, never executed')
    (game/'dinput8.dll').write_bytes(b'original ref')
    (game/'reframework').mkdir(exist_ok=True)
    (game/'reframework/hdr_tone_curve.ini').write_text('; custom user curve\n')
    (game/'dxgi.dll').write_bytes(b'original conflict')
    (game/'user-save.dat').write_bytes(b'must not change')
    old=snapshot(game)
    dry='--dry-run' if platform=='bash' else '-DryRun'
    uninstall='--uninstall' if platform=='bash' else '-Uninstall'
    move='--move-conflicts' if platform=='bash' else '-MoveConflicts'
    run(platform,game,dry);assert snapshot(game)==old
    assert not list(game.glob('.dmc5-ref-hdr-backup-*'))
    results.append(platform+': dry run passed')
    run(platform,game);installed=snapshot(game)
    assert installed['reframework/hdr_tone_curve.ini']==old['reframework/hdr_tone_curve.ini']
    assert installed['dxgi.dll']==old['dxgi.dll']
    assert (game/'reframework/hdr_tone_curve.ini.new').is_file()
    assert installed['dinput8.dll']==json.loads((root/'release/binaries.json').read_text())['dinput8.dll']['sha256']
    results.append(platform+': overwrite, custom INI preserve, noninteractive conflict passed')
    run(platform,game);assert snapshot(game)==installed
    run(platform,game,uninstall);assert snapshot(game)==installed
    run(platform,game,uninstall);assert snapshot(game)==old
    results.append(platform+': repeat and two-level uninstall passed')
    run(platform,game,move);assert not (game/'dxgi.dll').exists()
    run(platform,game,uninstall);assert snapshot(game)==old
    results.append(platform+': explicit conflict backup/restore passed')
    wrong='--sha256' if platform=='bash' else '-Sha256'
    # Avoid duplicate PS parameters; temporarily supply an archive with altered bytes instead.
    good=archive
    bad=work/'bad.zip';bad.write_bytes(b'not the release');archive=bad
    run(platform,game,expected=1);archive=good;assert snapshot(game)==old
    results.append(platform+': SHA mismatch refused before file mutation')
    # Minimal empty installation, including INI removal on uninstall.
    clean=work/(platform+' clean');clean.mkdir(exist_ok=True);(clean/'DevilMayCry5.exe').write_bytes(b'mock')
    cleanold=snapshot(clean);run(platform,clean);assert (clean/'reframework/hdr_tone_curve.ini').is_file()
    run(platform,clean,uninstall);assert snapshot(clean)==cleanold
    results.append(platform+': clean install/uninstall passed')
    # Symlink injection must never overwrite outside the game root.
    target=work/(platform+' outside');target.write_text('outside')
    (clean/'dinput8.dll').symlink_to(target)
    run(platform,clean,expected=1);assert target.read_text()=='outside';(clean/'dinput8.dll').unlink()
    results.append(platform+': symlink refused')
    # Detect a process named like DMC5 without launching the game.
    mock=subprocess.Popen(['bash','-c','exec -a DevilMayCry5.exe sleep 120'])
    try:run(platform,game,dry,expected=1)
    finally:mock.terminate();mock.wait()
    results.append(platform+': running-game refusal passed')

# Steam modern VDF + flatpak root + external library with spaces.
home=work/'fake-home';steam=home/'.var/app/com.valvesoftware.Steam/.local/share/Steam';(steam/'steamapps').mkdir(parents=True)
lib=work/'external Steam library';game=lib/'steamapps/common/Devil May Cry 5';game.mkdir(parents=True)
(game/'DevilMayCry5.exe').write_bytes(b'mock')
(steam/'steamapps/libraryfolders.vdf').write_text('"libraryfolders"\n{\n"1"\n{\n"path" "'+str(lib)+'"\n"apps" { "601150" "1" }\n}\n}\n')
(lib/'steamapps/appmanifest_601150.acf').write_text('"AppState" { "appid" "601150" "installdir" "Devil May Cry 5" }')
env=os.environ.copy();env['HOME']=str(home)
out=run('bash',None,'--dry-run',env=env);assert str(game) in out
results.append('bash: Flatpak + modern libraryfolders + external path spaces autodetection passed')
# Legacy VDF path format and ~/.steam/steam root.
shutil.rmtree(home);steam=home/'.steam/steam';(steam/'steamapps').mkdir(parents=True)
(steam/'steamapps/libraryfolders.vdf').write_text('"LibraryFolders" { "1" "'+str(lib)+'" }')
out=run('bash',None,'--dry-run',env=env);assert str(game) in out
results.append('bash: legacy libraryfolders + ~/.steam/steam autodetection passed')
(work/'results.json').write_text(json.dumps(results,indent=2)+'\n')
print('\n'.join(results))
print('Evidence directory:',work)
