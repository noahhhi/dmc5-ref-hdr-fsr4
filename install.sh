#!/usr/bin/env bash
# MIT, Copyright (c) 2026 noahhhi
set -euo pipefail
VERSION=v1.1.0
REPO=noahhhi/dmc5-ref-hdr-fsr4
SHA256=645675ffdab44c91b5713d3e2644eaf107e55f3f66656e400b7b110e78734421
GAME_DIR='' ARCHIVE_URL='' EXPECTED='' ACTION=install DRY=0 FULL=0 MOVE=0 NONINTERACTIVE=0
OPTIONAL_ARGS=()
usage() { cat <<'HELP'
Usage: install.sh [--game-dir DIR] [--dry-run] [--full] [--uninstall]
  --full                 Print Full-model launch options; do not edit Steam.
  --move-conflicts        Explicitly back up/remove dxgi/OptiScaler files.
  --with-amd-fsr4 --with-dlss --with-xess --with-all  Optional DLLs (interactive default AMD; unattended default none).
  --accept-eula           Accept licenses of all selected components.
  --accept-amd-eula --accept-dlss-license --accept-xess-license  Separate consent.
  --component-source official|swapper  NVIDIA/Intel source; default official.
  --dlss-tag TAG --xess-tag TAG  Official tag or Swapper version; default latest.
  --non-interactive      Never prompt; explicit license consent is required.
  AMD uses the unmodified pinned FSR4Injector recipe; only FSR4.1.2 is supported.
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
        --non-interactive) NONINTERACTIVE=1; shift ;;
        --with-amd-fsr4|--with-dlss|--with-xess|--with-all|--accept-amd-eula|--accept-dlss-license|--accept-xess-license|--accept-eula)
            OPTIONAL_ARGS+=("$1"); shift ;;
        --component-source|--dlss-tag|--xess-tag)
            OPTIONAL_ARGS+=("$1" "${2:?Missing optional component value}"); shift 2 ;;
        --help|-h) usage; exit 0 ;;
        *) printf 'Unknown option: %s\n' "$1" >&2; usage; exit 2 ;;
    esac
done
for dep in python3 curl; do command -v "$dep" >/dev/null || { echo "Missing required tool: $dep. Install curl and Python 3.8+ with your distribution package manager, then rerun. No game files were changed." >&2; exit 1; }; done
if [[ -n "$ARCHIVE_URL" || -n "$EXPECTED" ]]; then
    [[ -n "$ARCHIVE_URL" && "$EXPECTED" =~ ^[a-fA-F0-9]{64}$ ]] || { echo 'Override requires URL and 64-digit SHA256.' >&2; exit 2; }
else
    : # Resolve the latest release only after game/path validation, never on uninstall.
fi
# A curl pipe may still have a controlling terminal for the component menu.
INTERACTIVE=0
[[ -t 1 && -r /dev/tty && "$NONINTERACTIVE" == 0 ]] && INTERACTIVE=1
export GAME_DIR ARCHIVE_URL EXPECTED ACTION DRY FULL MOVE INTERACTIVE VERSION REPO
python3 -I - "${OPTIONAL_ARGS[@]}" <<'PY'
import datetime, hashlib, json, os, pathlib, re, shlex, shutil, stat, subprocess, sys, tempfile, zipfile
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
            if dest.is_file() and digest(dest) == r['original_sha256']: continue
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
                if not os.environ['ARCHIVE_URL']:
                    checksums = subprocess.check_output(['curl','--fail','--location','--silent','--show-error',
                        '--retry','3','--proto','=https','--proto-redir','=https',
                        'https://github.com/'+os.environ['REPO']+'/releases/latest/download/SHA256SUMS'],text=True)
                    rows = re.findall(r'(?m)^([a-fA-F0-9]{64})  (dmc5-ref-hdr-fsr4-(v[0-9]+\.[0-9]+\.[0-9]+)\.zip)$',checksums)
                    if len(rows)!=1: raise RuntimeError('Latest release checksum manifest is invalid or ambiguous.')
                    expected,filename,version=rows[0]
                    os.environ['ARCHIVE_URL']='https://github.com/'+os.environ['REPO']+'/releases/download/'+version+'/'+filename
                    os.environ['EXPECTED']=expected;os.environ['VERSION']=version
                    print('Latest release:',version)

                subprocess.run(['curl', '--fail', '--location', '--silent', '--show-error', '--retry', '3',
                                '--proto', '=https,http,file', '--proto-redir', '=https,http',
                                os.environ['ARCHIVE_URL'], '-o', str(archive)], check=True)
                if digest(archive).lower() != os.environ['EXPECTED'].lower(): raise RuntimeError('SHA256 mismatch; installation refused.')
                with zipfile.ZipFile(archive) as z:
                    names = set()
                    for f in z.infolist():
                        if f.is_dir(): continue
                        name = f.filename; target = safe(payload, name)
                        allowed = name in ('dinput8.dll', 'amd_fidelityfx_dx12.dll', 'amd_fidelityfx_upscaler_dx12.dll', 'amdxc64.dll', ini, 'README_INSTALL.txt', 'SHA256SUMS') or name.startswith('LICENSES/') or name in ('TOOLS/optional-components.py', 'TOOLS/optional-components.ps1', 'TOOLS/fsr4_dll.py')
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
                # Helpers are covered by both the pinned ZIP SHA and its per-file manifest.
                components = {}
                optional = temp/'optional'
                helper_args = sys.argv[1:]
                if os.environ['INTERACTIVE'] == '1': helper_args += ['--interactive']
                if dry: helper_args += ['--dry-run']
                if helper_args and helper_args != ['--dry-run']:
                    helper = safe(payload, 'TOOLS/optional-components.py')
                    if not helper.is_file(): raise RuntimeError('This release lacks optional-component helpers.')
                    subprocess.run([sys.executable, '-I', str(helper), '--output', str(optional), '--game-dir', str(game)] + helper_args, check=True)
                    for row in json.loads((optional/'components.json').read_text()):
                        name = row['path']
                        if name not in ('amdxcffx64.dll','nvngx_dlss.dll','libxess.dll') or name in components: raise RuntimeError('Unexpected optional component')
                        if digest(safe(optional,name)) != row['sha256']: raise RuntimeError('Optional component SHA256 mismatch')
                        components[name] = row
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
                for name in sorted((actual | {'SHA256SUMS'}) - {n for n in actual if n.startswith('TOOLS/')}):
                    destname = ini + '.new' if name == ini and (game/ini).exists() else name
                    dest = safe(game, destname)
                    if dest.exists() and not dest.is_file(): raise RuntimeError('Not a file: ' + str(dest))
                    operations.append((destname, payload/name))
                operations.extend((name, safe(optional,name)) for name in sorted(components))
                if move: operations.extend((name, None) for name in conflicts)
                # Installed inventory excludes helper code and follows preserved-INI renaming.
                (payload/'SHA256SUMS').write_text(''.join(digest(src)+'  '+name+'\n' for name,src in operations if src is not None and name!='SHA256SUMS'))
                for name, _ in operations: safe(game, name)
                print('Validated archive and optional components. Planned operations:', len(operations))
                if dry:
                    print('Dry-run: no game files changed.')
                else:
                    check_running()
                    stamp = datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%S%fZ')
                    backup = game/('.dmc5-ref-hdr-backup-' + stamp); backup.mkdir()
                    records = []
                    for name, _ in operations:
                        dest = safe(game, name); existed = dest.is_file()
                        record = {'path': name, 'existed': existed, 'original_sha256': digest(dest) if existed else None}
                        if name in components: record['component'] = components[name]
                        records.append(record)
                        if existed:
                            saved = safe(backup/'files', name); saved.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(dest, saved)
                    (backup/'manifest.json').write_text(json.dumps(records, indent=2))
                    try:
                        for name, src in operations:
                            dest = safe(game, name)
                            if src is None: dest.unlink()
                            else:
                                dest.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(src, dest)
                        (backup/'complete').write_text(os.environ['VERSION']+'\n')
                    except BaseException:
                        restore(game, backup, records)
                        raise
                    print('Installed. Backup:', backup)
                    print('Existing HDR INI preserved; new template is hdr_tone_curve.ini.new when applicable.')
            print('Summary: REF + HDR + DirectFSR4 core ' + ('validated (dry-run).' if dry else 'installed.'))
            for row in components.values(): print('  '+row['path']+': '+row['version'])
            print('Steam > Properties > General > Launch Options (copy this line; not changed automatically):')
            prefix = 'FSR4I_FAMILY=143 FSR4I_REV=40 ' if os.environ['FULL'] == '1' else ''
            print(prefix + 'WINEDLLOVERRIDES="dxgi=n,b;amdxc64=n,b" %COMMAND%')
            print('In game: Insert > TemporalUpscaler. Direct FSR4 + Native AA is the new-install default.')
            print('For DLSS/XeSS: disable Direct FSR4, restart the game, then choose Upscale Type.')
            if any((game/n).is_file() for n in ('nvngx_dlss.dll','libxess.dll')) and not (game/'PDPerfPlugin.dll').is_file():
                print('DLSS/XeSS still need your compatible PDPerfPlugin.dll. It is not downloaded automatically.')
            if not (game/'amdxcffx64.dll').is_file() and not dry:
                print('DirectFSR4 is not ready: rerun with --with-amd-fsr4 to obtain the required AMD file.')
            print('Uninstall: curl -fsSL https://raw.githubusercontent.com/noahhhi/dmc5-ref-hdr-fsr4/main/install.sh | bash -s -- --uninstall --game-dir '+shlex.quote(str(game)))

    finally:
        lock.rmdir()
except Exception as e:
    print('ERROR:', e, '\nInstallation stopped. Close DMC5 and retry; for download errors check your network. For a checksum error, retry the official release and do not use an unverified file.', file=sys.stderr)
    sys.exit(1)
PY
