import base64, pathlib, shutil
# Remove stale generated iOS files committed in the snapshot; flutter pub get
# regenerates them with runner-local paths. Stale SPM package/Generated.xcconfig
# with another machine's absolute paths breaks the Runner scheme build.
for stale in [
    'app/ios/Flutter/ephemeral',
    'app/ios/Flutter/Generated.xcconfig',
    'app/ios/Flutter/flutter_export_environment.sh',
    'app/.dart_tool',
]:
    p = pathlib.Path(stale)
    if p.is_dir():
        shutil.rmtree(p); print('removed stale', stale)
    elif p.exists():
        p.unlink(); print('removed stale', stale)
EXT={'.png','.jpg','.jpeg','.webp','.ttf','.otf','.jar','.ico'}
for p in pathlib.Path('.').rglob('*'):
    if p.is_file() and p.suffix.lower() in EXT:
        d=p.read_bytes()
        try:
            dec=base64.b64decode(d.strip(),validate=True)
            p.write_bytes(dec); print('decoded',p)
        except Exception: pass
