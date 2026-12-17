import base64, pathlib
EXT={'.png','.jpg','.jpeg','.webp','.ttf','.otf','.jar','.ico'}
for p in pathlib.Path('.').rglob('*'):
    if p.is_file() and p.suffix.lower() in EXT:
        d=p.read_bytes()
        try:
            dec=base64.b64decode(d.strip(),validate=True)
            p.write_bytes(dec); print('decoded',p)
        except Exception: pass
