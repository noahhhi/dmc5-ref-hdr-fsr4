#!/usr/bin/env bash
# MIT, Copyright (c) 2026 noahhhi
set -euo pipefail
VERSION=v1.0.0
REPO=noahhhi/dmc5-ref-hdr-fsr4
SHA256=baf53cbe0478ea186ae16287485e6f60173f7da1c221b52274f5877924790dbc
GAME_DIR='' ARCHIVE_URL='' EXPECTED='' ACTION=install DRY=0 FULL=0 MOVE=0
usage() { cat <<'HELP'
Usage: install.sh [--game-dir DIR] [--dry-run] [--full] [--uninstall]
  --full                 Print Full-model launch options; do not edit Steam.
  --move-conflicts        Explicitly back up/remove dxgi/OptiScaler files.
  --archive-url URL --sha256 HASH   Local test/mirror override (both required).
Uninstall restores the latest successful backup, including overwritten files.
HELP
}
while (($#)); do
    case "$1" in
        --game-dir) GAME_DIR=${2:?Missing game directory}; shift 2 ;;
        --archive-url) ARCHIVE_URL=${2:?Missing URL}; shift 2 ;;
        --sha256) EXPECTED=${2:?Missing SHA256}; shift 2 ;;
        --uninstall) ACTION=uninstall; shift ;;
        --dry-run) DRY=1; shift ;;
        --full) FULL=1; shift ;;
        --move-conflicts) MOVE=1; shift ;;
        --help|-h) usage; exit 0 ;;
        *) printf 'Unknown option: %s\n' "$1" >&2; usage; exit 2 ;;
    esac
done
for dep in python3 curl; do command -v "$dep" >/dev/null || { echo "Required: $dep" >&2; exit 1; }; done
if [[ -n "$ARCHIVE_URL" || -n "$EXPECTED" ]]; then
    [[ -n "$ARCHIVE_URL" && "$EXPECTED" =~ ^[a-fA-F0-9]{64}$ ]] || { echo 'Override requires URL and 64-digit SHA256.' >&2; exit 2; }
else
    ARCHIVE_URL="https://github.com/$REPO/releases/download/$VERSION/dmc5-ref-hdr-fsr4-$VERSION.zip"
    EXPECTED=$SHA256
fi
# Input from a curl pipe is non-interactive: leave conflicts untouched by default.
INTERACTIVE=0
[[ -t 0 && -t 1 ]] && INTERACTIVE=1
export GAME_DIR ARCHIVE_URL EXPECTED ACTION DRY FULL MOVE INTERACTIVE
python3 -I - <<'PY'
import datetime, hashlib, json, os, pathlib, re, shutil, stat, subprocess, sys, tempfile, zipfile
P = pathlib.Path
ini = 'reframework/hdr_tone_curve.ini'

def check_running():
    for item in P('/proc').glob('[0-9]*/cmdline'):
        try:
            argv = item.read_bytes().decode(errors='replace').split('\0')
            if any(re.split(r'[/\\]', a)[-1].lower() == 'devilmaycry5.exe' for a in argv):
                raise RuntimeError('DevilMayCry5.exe is running. Exit the game first.')
        except (FileNotFoundError, PermissionError, ProcessLookupError):
            pass

def pairs(text):
    # Quoted VDF fields, including escaped backslashes and spaces.
    return [(a.replace('\\\\', '\\').replace('\\"', '"'), b.replace('\\\\', '\\').replace('\\"', '"'))
            for a, b in re.findall(r'"((?:\\.|[^"\\])*)"\s*"((?:\\.|[^"\\])*)"', text)]

def locate():
    if os.environ['GAME_DIR']:
        return P(os.environ['GAME_DIR']).expanduser().resolve(strict=True)
    home = P.home()
    roots = [home/'.local/share/Steam', home/'.steam/steam', home/'.steam/root',
             home/'.var/app/com.valvesoftware.Steam/.local/share/Steam',
             home/'.var/app/com.valvesoftware.Steam/.steam/steam']
    libraries = set(p.resolve() for p in roots if p.is_dir())
    for root in tuple(libraries):
        for vdf in [root/'steamapps/libraryfolders.vdf', root/'config/libraryfolders.vdf']:
            if vdf.is_file():
                for k, v in pairs(vdf.read_text(errors='replace')):
                    if k == 'path' or (k.isdigit() and ('/' in v or '\\' in v)):
                        libraries.add(P(v).expanduser().resolve())
    found = set()
    for root in libraries:
        manifest = root/'steamapps/appmanifest_601150.acf'
        if manifest.is_file():
            fields = dict(pairs(manifest.read_text(errors='replace')))
            name = fields.get('installdir', '')
            if name and '/' not in name and '\\' not in name and name not in ('.', '..'):
                game = root/'steamapps/common'/name
                if game.is_dir(): found.add(game.resolve())
    if len(found) != 1:
        raise RuntimeError('Cannot uniquely locate AppID 601150; use --game-dir DIR. Found: ' + str(sorted(map(str, found))))
    return found.pop()

def safe(base, rel):
    if not rel or '\\' in rel or ':' in rel or any(ord(c) < 32 for c in rel):
        raise RuntimeError('Unsafe path: ' + repr(rel))
    parts = rel.split('/')
    if any(x in ('', '.', '..') for x in parts): raise RuntimeError('Unsafe path: ' + rel)
    cur = base
    for part in parts:
        cur /= part
        if cur.is_symlink(): raise RuntimeError('Refusing symlink: ' + str(cur))
    return cur

def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for block in iter(lambda: f.read(1024*1024), b''): h.update(block)
    return h.hexdigest()

def restore(game, backup, records):
    # Validate everything before touching the installation.
    for r in records:
        dest = safe(game, r['path'])
        if dest.exists() and not dest.is_file(): raise RuntimeError('Not a file: ' + str(dest))
        if r['existed']:
            src = safe(backup/'files', r['path'])
            if not src.is_file() or digest(src) != r['original_sha256']:
                raise RuntimeError('Damaged backup: ' + str(src))
    for r in reversed(records):
        dest = safe(game, r['path'])
        if r['existed']:
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(safe(backup/'files', r['path']), dest)
        elif dest.exists(): dest.unlink()

try:
    check_running()
    game = locate()
    if not (game/'DevilMayCry5.exe').is_file(): raise RuntimeError('Game directory must contain DevilMayCry5.exe')
    dry = os.environ['DRY'] == '1'
    print('Game directory:', game)
    lock = game/'.dmc5-ref-hdr-install.lock'
    lock.mkdir()  # Refuse concurrent installs (including another platform's installer).
    try:
        if os.environ['ACTION'] == 'uninstall':
            candidates = sorted(p for p in game.glob('.dmc5-ref-hdr-backup-*') if p.is_dir() and not p.is_symlink() and (p/'complete').is_file())
            if not candidates: raise RuntimeError('No completed backup found.')
            backup = candidates[-1]
            records = json.loads(safe(backup, 'manifest.json').read_text())
            print('Restore backup:', backup)
            if not dry:
                check_running()
                restore(game, backup, records)
                backup.rename(game/backup.name.replace('-backup-', '-restored-', 1))
            print('Uninstall complete.' if not dry else 'Dry-run: no game files changed.')
        else:
            with tempfile.TemporaryDirectory(prefix='dmc5-ref-download-') as temp:
                temp = P(temp); archive = temp/'release.zip'; payload = temp/'payload'; payload.mkdir()
                subprocess.run(['curl', '--fail', '--location', '--silent', '--show-error', '--retry', '3',
                                '--proto', '=https,http,file', '--proto-redir', '=https,http',
                                os.environ['ARCHIVE_URL'], '-o', str(archive)], check=True)
                if digest(archive).lower() != os.environ['EXPECTED'].lower(): raise RuntimeError('SHA256 mismatch; installation refused.')
                with zipfile.ZipFile(archive) as z:
                    names = set()
                    for f in z.infolist():
                        if f.is_dir(): continue
                        name = f.filename; target = safe(payload, name)
                        allowed = name in ('dinput8.dll', 'amd_fidelityfx_dx12.dll', 'amd_fidelityfx_upscaler_dx12.dll', 'amdxc64.dll', ini, 'README_INSTALL.txt', 'SHA256SUMS') or name.startswith('LICENSES/')
                        if not allowed or name.lower() in names or stat.S_ISLNK(f.external_attr >> 16): raise RuntimeError('Unexpected archive entry: ' + name)
                        if f.file_size > 256*1024*1024: raise RuntimeError('Oversized archive entry')
                        names.add(name.lower()); target.parent.mkdir(parents=True, exist_ok=True)
                        with z.open(f) as source, target.open('wb') as out: shutil.copyfileobj(source, out)
                listed = set()
                for line in (payload/'SHA256SUMS').read_text().splitlines():
                    sha, name = line.split('  ', 1)
                    if name in listed or digest(safe(payload, name)) != sha: raise RuntimeError('Invalid payload SHA256: ' + name)
                    listed.add(name)
                actual = {p.relative_to(payload).as_posix() for p in payload.rglob('*') if p.is_file()} - {'SHA256SUMS'}
                if actual != listed or not {'dinput8.dll', ini} <= actual: raise RuntimeError('Incomplete payload manifest')
                conflicts = [name for name in ('dxgi.dll', 'OptiScaler.dll', 'OptiScaler.asi', 'OptiScaler.ini') if (game/name).exists()]
                move = os.environ['MOVE'] == '1'
                if conflicts:
                    print('WARNING: possible ReShade/OptiScaler conflict:', ', '.join(conflicts))
                    if not move and os.environ['INTERACTIVE'] == '1' and not dry:
                        with open('/dev/tty', 'r+') as tty:
                            tty.write('Move these files into the backup? [y/N] '); tty.flush()
                            move = tty.readline().strip().lower() in ('y', 'yes')
                    if not move: print('Conflicting files left untouched. Pure REF is recommended.')
                operations = []
                for name in sorted(actual | {'SHA256SUMS'}):
                    destname = ini + '.new' if name == ini and (game/ini).exists() else name
                    dest = safe(game, destname)
                    if dest.exists() and not dest.is_file(): raise RuntimeError('Not a file: ' + str(dest))
                    operations.append((destname, payload/name))
                if move: operations.extend((name, None) for name in conflicts)
                for name, _ in operations: safe(game, name)
                print('Validated archive. Files to install:', len(actual) + 1)
                if dry:
                    print('Dry-run: no game files changed.')
                else:
                    check_running()
                    stamp = datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%S%fZ')
                    backup = game/('.dmc5-ref-hdr-backup-' + stamp); backup.mkdir()
                    records = []
                    for name, _ in operations:
                        dest = safe(game, name); existed = dest.is_file()
                        records.append({'path': name, 'existed': existed, 'original_sha256': digest(dest) if existed else None})
                        if existed:
                            saved = safe(backup/'files', name); saved.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(dest, saved)
                    (backup/'manifest.json').write_text(json.dumps(records, indent=2))
                    try:
                        for name, src in operations:
                            dest = safe(game, name)
                            if src is None: dest.unlink()
                            else:
                                dest.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(src, dest)
                        (backup/'complete').write_text('v1.0.0\n')
                    except BaseException:
                        restore(game, backup, records)
                        raise
                    print('Installed. Backup:', backup)
                    print('Existing HDR INI preserved; new template is hdr_tone_curve.ini.new when applicable.')
            print('Steam > Properties > General > Launch Options (not changed automatically):')
            prefix = 'FSR4I_FAMILY=143 FSR4I_REV=40 ' if os.environ['FULL'] == '1' else ''
            print(prefix + 'WINEDLLOVERRIDES="dxgi=n,b;amdxc64=n,b" %COMMAND%')
            print('dinput8 override is not needed on the verified Proton 11 setup. If REF does not load, add dinput8=n,b.')
            print('Optional DLSS/XeSS: Insert > TemporalUpscaler > disable Direct FSR4 > restart > Upscale Type.')
            print('Get PDPerfPlugin.dll from praydog/REFramework-nightly upscaler build (check asset contents); nvngx_dlss.dll from NVIDIA DLSS SDK; libxess.dll from Intel XeSS SDK. Put them next to DevilMayCry5.exe.')
            for name in ('PDPerfPlugin.dll', 'nvngx_dlss.dll', 'libxess.dll', 'amdxcffx64.dll'):
                if not (game/name).is_file(): print('NOTE: missing optional/user-supplied', name)
            print('IMPORTANT: amdxcffx64.dll is NOT bundled (AMD driver EULA). DirectFSR4 requires it. Get it legally from AMD Adrenalin 26.10.1 / Rayekkk/FSR4Injector instructions: https://github.com/Rayekkk/FSR4Injector . Do not use random DLL websites.')
    finally:
        lock.rmdir()
except Exception as e:
    print('ERROR:', e, file=sys.stderr)
    sys.exit(1)
PY
