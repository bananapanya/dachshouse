# DachsHouse 개발 안내

맥의 저장 공간을 보고 앱·캐시·AI 기록을 휴지통으로 옮기는 macOS 앱. SwiftUI, 외부 의존성 없음. 화면은 한국어.

사용자 파일을 옮기는 앱이다. **정리 코드를 고치기 전에 [.claude/rules/cleanup.md](.claude/rules/cleanup.md)를, 화면을 고치기 전에 [.claude/rules/ui.md](.claude/rules/ui.md)를 읽는다.**

## 명령

```sh
./build.sh                 # build/DachsHouse.app 생성 (현재 CPU 아키텍처, ad-hoc 서명)
open build/DachsHouse.app
./test.sh                  # 전체 검사. 성공하면 PASS 한 줄
./test.sh --audit          # 위 검사 + 현재 Mac의 앱·AI 파일 수 집계 (읽기 전용)
```

- Xcode 프로젝트도 Package.swift도 없다. `build.sh`는 `Sources/*.swift`를 모두 컴파일한다.
- `test.sh`는 파일을 **하나씩 나열한다**. 화면이 아닌 Swift 파일을 새로 만들면 `test.sh`에도 넣는다.
- 실행 중인 앱은 빌드해도 바뀌지 않는다. 끄고 다시 연다.
- ad-hoc 서명이라 다시 빌드하면 전체 디스크 접근 권한을 다시 켜야 할 수 있다.

## 구조

| 파일 | 맡은 일 |
| --- | --- |
| `HouseApp.swift` | 앱 시작점, 메뉴와 단축키, GitHub·후원 주소(`ProjectLink`) |
| `HouseModel.swift` | 화면 상태 전부(`@MainActor`). 검사·이동·비우기를 백그라운드로 보내고 결과를 받는다 |
| `Files.swift` | 핵심 타입(`Layout`, `MacApp`, `Rule`, `Candidate`, `Stamp`, `Usage`), 앱 목록, 앱·AI 정리 규칙 |
| `DevCache.swift` | 빌드 캐시 규칙(`devRules`), 병렬 처리(`parallelMap`) |
| `Placement.swift` | 앱 위치 분류(설치됨·설치 안 됨·빌드 사본·웹 바로가기), 잔여 파일 규칙(`leftovers`) |
| `InstallSource.swift` | 설치 출처 판별, Homebrew Cask 목록, `runCommand` |
| `CaskRemoval.swift` | `brew uninstall` 실행(직접 또는 터미널) |
| `Disk.swift` | 용량 이력 저장, **휴지통 이동과 직전 재확인(`moveToTrash`)** |
| `TrashBin.swift` | 휴지통 목록과 비우기(Finder에 AppleScript) |
| `Permissions.swift` | 지운 앱에 남은 권한 찾기(권한 DB 읽기 전용)와 초기화(`tccutil`) |
| `Measure.c` | 폴더 크기와 가장 최근 수정 시각(`fts`) |
| `Content.swift` | 사이드바, 화면 전환, 시트 |
| `Overview` · `CleanupView` · `TrashView` · `PermissionsView` · `SourceViews` · `Theme` | 화면과 공용 스타일 |

데이터 흐름:

```
Layout.*Rules() → [Rule] → Rule.item() → [Candidate] → 사용자가 선택 → ReviewSheet → Layout.moveToTrash()
   어디를 볼지              실제 파일 확인·크기 측정                          규칙을 다시 만들어 재확인 후 이동
```

`Layout`은 모든 경로의 출발점이다. `Layout(home:roots:temp:)`에 임시 폴더를 넣으면 실제 홈, Homebrew, Spotlight를 건드리지 않고 검사할 수 있다.

## 저장하는 값

- `~/Library/Application Support/DachsHouse/monitor-v1.json`: 용량 이력과 모니터링 폴더. 최근 하루는 모두, 그 전은 시간당 하나씩 28일 보관한다.
  - 저장하는 타입에 필드를 더할 때는 **Optional**로 한다. 아니면 예전 기록을 못 읽는다(`Usage.newest` 참고).
  - 기록을 읽지 못하면 `historyReadable`이 꺼져 저장을 멈춘다. 원본을 덮어쓰지 않기 위해서다.
- UserDefaults: `houseAppearance`, `appFolders`, `projectFolders`

## 작업 규칙

- **자동으로 파일을 훑지 않는다.** 앱이 주기적으로 하는 일은 여유 공간 확인(1시간)뿐이다. 폴더 측정은 새로 고침을 누를 때만, 빌드 캐시 검사는 검사 시작을 누를 때만 한다. 검사 결과는 다시 검사할 때까지 남긴다.
- 파일을 읽는 일은 `Task.detached`에서 하고, 결과만 메인 액터에서 반영한다.
- Swift 5 모드, macOS 14 타깃, Command Line Tools만으로 빌드되어야 한다. 뷰 상태는 `@State` 대신 `@HouseState`를 쓴다.
- 화면 문구는 한국어, 코드 주석과 커밋 메시지는 영어. 주석은 이유가 코드에 안 보일 때만 쓴다.
- 정리 규칙을 바꾸면 `Tests/Checks.swift`에 검사를 추가한다. **지워야 할 것을 찾는지와 남겨야 할 것을 남기는지를 둘 다** 확인한다.
- 사용자가 보는 동작이 바뀌면 `README.md`도 고친다. README는 사용자용이다. 구현 설명은 여기와 `.claude/rules/`에 둔다.
- 번들 ID `local.dachshouse.DachsHouse`는 `Info.plist`, `build.sh`, `Files.swift` 세 곳에 있다. 함께 바꾼다.

## 그림

- 마스코트: 원본과 생성 지시문은 `Artwork/poses/`, 앱에 들어가는 축소본은 `Resources/Dachs-*.png`. 설명은 [Resources/Artwork.md](Resources/Artwork.md).
- README 그림은 `docs/images/`에 라이트·다크 한 쌍으로 둔다. 실제 화면 뷰에 예시 데이터를 넣고 `NSHostingView.cacheDisplay`로 그렸다. **실제 Mac의 앱·프로젝트 이름이 보이는 캡처를 올리지 않는다.** 공개 레포다.
