from pathlib import Path
import shutil
root=Path(__file__).resolve().parent.parent
stage=root/'build/redesign-project'
stage.mkdir(parents=True,exist_ok=True)
for name in ['pubspec.yaml','pubspec.lock','analysis_options.yaml','.metadata']:
    if (root/name).exists(): shutil.copy2(root/name,stage/name)
for name in ['lib','assets','windows']:
    shutil.copytree(root/name,stage/name,dirs_exist_ok=True,ignore=shutil.ignore_patterns('ephemeral'))
cached=root/'build/windows/x64/firebase_cpp_sdk_windows_12.7.0.zip'
target=stage/'build/windows/x64'/cached.name
target.parent.mkdir(parents=True,exist_ok=True)
if not target.exists(): shutil.copy2(cached,target)
print(stage)
