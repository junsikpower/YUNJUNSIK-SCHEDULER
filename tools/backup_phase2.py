from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

target = Path('rollback/before-phase2.zip')
if not target.exists():
    files = [p for root in ['lib', 'android/app/src', 'windows/runner'] for p in Path(root).rglob('*') if p.is_file()]
    files += [Path(p) for p in ['pubspec.yaml', 'pubspec.lock', 'firebase.json', 'android/app/build.gradle.kts']]
    with ZipFile(target, 'w', ZIP_DEFLATED) as archive:
        for file in files:
            if file.as_posix() != 'lib/engine/schedule_events.dart':
                archive.write(file, file.as_posix())
    print(f'Backed up {len(files)} files')
else:
    print('Backup already exists; preserved')
