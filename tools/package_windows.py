from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
import hashlib
import json
import sys

root = Path(__file__).resolve().parent.parent
release = Path(sys.argv[1]) if len(sys.argv) > 1 else root / 'build/windows/x64/runner/Release'
executables = list(release.glob('*.exe'))
if (release / 'junsik_planner.exe').exists():
    executables = [release / 'junsik_planner.exe']
if not executables or not (release / 'data').is_dir():
    raise SystemExit('A complete Windows release build is required before packaging.')
destination = root / 'dist'
destination.mkdir(exist_ok=True)
version = next(line.split(':', 1)[1].strip().split('+')[0] for line in (root / 'pubspec.yaml').read_text(encoding='utf-8').splitlines() if line.startswith('version:'))
archive_path = destination / f'scheduler-windows-{version}.zip'
with ZipFile(archive_path, 'w', ZIP_DEFLATED) as archive:
    for file in sorted(release.rglob('*')):
        if file.is_file():
            if file.suffix == '.exe' and file not in executables:
                continue
            archive.write(file, Path('Scheduler') / file.relative_to(release))
with archive_path.open('rb') as stream:
    checksum = hashlib.file_digest(stream, 'sha256').hexdigest()
(destination / 'windows-SHA256SUMS.txt').write_text(f'{checksum}  {archive_path.name}\n', encoding='ascii')
print(json.dumps({'file': str(archive_path), 'sha256': checksum, 'length': archive_path.stat().st_size,
                  'executables': [exe.name for exe in executables]}))
