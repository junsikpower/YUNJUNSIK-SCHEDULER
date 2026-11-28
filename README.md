# 스케줄러 개선 작업

기존 Flutter / Firebase 스케줄러의 호환 개선 프로젝트.

- 기획: [문제별 해결 방법과 변경사항](docs/개선기획.md)
- 모바일 기준: Galaxy A17 / Android 16 / One UI 8.5 / APK 직접 설치
- 데스크톱 기준: Windows

## 개발·검증

```powershell
flutter pub get
flutter analyze
flutter test
```

새 체크아웃에서는 Firebase CLI와 FlutterFire CLI를 준비한 뒤 `flutterfire configure --platforms=android,windows`로 환경별 Firebase 설정을 생성한다. 기존 기기를 업데이트할 때는 기존 Firebase 프로젝트와 앱 서명을 사용한다. 앱 실행과 저장 시험에는 별도 Firebase 환경 또는 Emulator를 사용한다.

## 구현 범위와 운영 전환

파서·메모 선택·하단 알림, 가상 문서 편집과 검색, revision 저장 충돌 보호, 큰 원문 분할 저장, 공통 알림 이벤트, Android 네이티브 알림·화면 위 카드·수정 진입, Windows 복귀 처리를 구현했다. 1.2.0에서 하트 로고와 장식을 제거하고 밝은 제본 노트·달력 로고로 다시 디자인했다. [디자인·편집 모드·보호한 초안 설명](docs/재디자인.md)을 참고한다.

Firebase Spark 무료 요금제를 유지한다. 휴대폰은 사용자가 켜는 **상시 일정 지킴이**에서 기존 Firestore 변경을 직접 구독한다. 조용한 실행 알림과 끄기 버튼, 배터리 예외 설정, 마지막 서버 확인·적용 버전을 제공한다. 앱 화면을 닫아도 변경을 받을 수 있도록 구현했으며, 실제 A17의 절전·강제 종료·재부팅 동작은 실기기 시험으로 확인한다.

Cloud Functions 소스는 작업 이력으로 `functions/`에 보관하고 현재 배포 설정에서 제외했다. 요금제 전환·결제계정 연결은 수행하지 않는다. Windows release 번들과 A17·PC 실환경 검증 범위는 검증 문서에 기록한다.

테스트 화면은 `test/goldens/`에 보관한다.

## 전달 파일

1.2.2에서 보관 기록 복원 후 Windows 저장 충돌과 시작 시 알림 큐의 순환 대기를 수정했다. Windows는 같은 Firestore에 조건부 원자 REST 저장을 사용한다. [실제 재현·수정·검증 결과](docs/충돌원인과수정.md)를 참고한다.

- [검증 결과](docs/검증결과.md)
- [모바일 화면](test/goldens/editor-412.png)
- [PC 폭 화면](test/goldens/editor-1280.png)
- [키보드 입력 전용 화면](test/goldens/editor-412-keyboard.png)

1.2.4는 휴대폰 본문 입력 중 검색·보관 목록·상단 장식·자동 계획 바·하단 메뉴를 접어 키보드 위 공간을 본문에 배정한다. 키보드를 닫으면 저장 버튼과 기존 도구가 다시 나타난다. 검색창 입력은 그대로 사용할 수 있다.

1.2.5는 보관 섹션의 메모를 펼칠 때 발생하는 상태 저장 타입 충돌을 수정했다. 메모 선택·복사를 유지하고 긴 날짜 제목 줄바꿈과 같은 제목 섹션의 상태 구분을 적용했다. 현재 사용하는 Windows 실행 파일은 유지하고 수정본은 별도 폴더·ZIP으로 제공한다.

Android 1.2.6은 본문 한 번 누르기로 커서만 지정하고, 같은 곳을 빠르게 두 번 눌러 키보드와 본문 전용 화면을 연다. 키보드를 닫으면 커서 지정 상태로 돌아간다. Windows 배포본은 1.2.5를 유지한다.
