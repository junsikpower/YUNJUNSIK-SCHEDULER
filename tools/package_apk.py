from pathlib import Path
import hashlib
import json
import shutil

root = Path(__file__).resolve().parent.parent
source = root / 'build/app/outputs/flutter-apk/app-release.apk'
destination = root / 'dist'
destination.mkdir(exist_ok=True)
version = next(line.split(':', 1)[1].strip() for line in (root / 'pubspec.yaml').read_text(encoding='utf-8').splitlines() if line.startswith('version:'))
apk = destination / f'scheduler-{version}.apk'
shutil.copy2(source, apk)
checksum = hashlib.file_digest(apk.open('rb'), 'sha256').hexdigest()
(destination / 'SHA256SUMS.txt').write_text(f'{checksum}  {apk.name}\n', encoding='ascii')
print(json.dumps({'file': str(apk), 'length': apk.stat().st_size, 'sha256': checksum}))
