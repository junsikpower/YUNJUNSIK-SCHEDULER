from pathlib import Path
import hashlib,re
root=Path(__file__).resolve().parent.parent
for name in ['README.md','docs/검증결과.md','docs/변경사항과복구.md','docs/재디자인.md','docs/무료요금제운영.md']:
    p=root/name;s=p.read_text(encoding='utf-8')
    s=s.replace('dist/scheduler-1.2.0+4.apk','dist/scheduler-1.2.1+5.apk').replace('dist/scheduler-windows-1.2.0.zip','dist/scheduler-windows-1.2.1.zip')
    s=s.replace('junsik_scheduler_v3.exe','junsik_planner.exe')
    if name=='docs/검증결과.md':
        apk=root/'dist/scheduler-1.2.1+5.apk';win=root/'dist/scheduler-windows-1.2.1.zip'
        ah=hashlib.sha256(apk.read_bytes()).hexdigest();wh=hashlib.sha256(win.read_bytes()).hexdigest()
        s=re.sub(r'APK 크기: .*?\.',f'APK 크기: {apk.stat().st_size:,} bytes.',s)
        s=s.replace('9355d3f6242696f9ac5d220dc836f6f8e8cae3e39be6ea641a7a4204b7596ad7',ah)
        s=s.replace('19,617,226',f'{win.stat().st_size:,}').replace('d7796b568f5840317cf8019ba6c5d606dfaf5d526f7d8c1888c98dbe4ba2900b',wh)
        s=s.replace('1.2.0+4','1.2.1+5').replace('versionName 1.2.0, versionCode 4','versionName 1.2.1, versionCode 5')
    p.write_text(s,encoding='utf-8')
