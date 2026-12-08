# DachsHouse 개발 안내

맥의 저장 공간을 보고 앱·캐시·AI 기록을 휴지통으로 옮기는 macOS 앱. SwiftUI. 소스 빌드에는 외부 의존성이 없고, 배포본에만 Sparkle(자동 업데이트)이 들어간다. 화면은 한국어.

사용자 파일을 옮기는 앱이다. **정리 코드를 고치기 전에 [.claude/rules/cleanup.md](.claude/rules/cleanup.md)를, 화면을 고치기 전에 [.claude/rules/ui.md](.claude/rules/ui.md)를 읽는다.**

## 명령

```sh
./build.sh                 # build/DachsHouse.app 생성 (현재 CPU 아키텍처, Developer ID가 있으면 그것으로 서명)
open build/DachsHouse.app
./test.sh                  # 전체 검사. 성공하면 PASS 한 줄
./test.sh --audit          # 위 검사 + 현재 Mac의 앱·AI 파일 수 집계 (읽기 전용)
bash release.sh            # 배포본. Apple에 공증을 요청하고 build/release/files에 올릴 파일을 만든다
```

- Xcode 프로젝트도 Package.swift도 없다. `build.sh`는 `Sources/*.swift`를 모두 컴파일한다.
- `test.sh`는 파일을 **하나씩 나열한다**. 화면이 아닌 Swift 파일을 새로 만들면 `test.sh`에도 넣는다.
- 실행 중인 앱은 빌드해도 바뀌지 않는다. 끄고 다시 연다.
- Developer ID 인증서가 없는 Mac에서는 ad-hoc으로 서명한다. 그때는 다시 빌드하면 전체 디스크 접근 권한을 다시 켜야 할 수 있다.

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
| `Updates.swift` | 자동 업데이트(Sparkle)와 사이드바의 새 버전 표시. 소스 빌드에서는 아무 일도 하지 않는다 |
| `Relocation.swift` | 디스크 이미지·다운로드 폴더에서 실행하면 응용 프로그램 폴더로 옮기기(배포본만) |
| `Measure.c` | 폴더 크기와 가장 최근 수정 시각(`fts`) |
| `Tidy.swift` | 폴더 정리: 중복 파일(SHA-256), 버전 찾기(`VersionMatcher`), 분류 규칙(`SortRule`: 조건 `RuleCondition` + 폴더 단계 `FolderSegment`), **이동 직전 재확인(`applyTidy`)**, 되돌리기 기록(`TidyLog`) |
| `Content.swift` | 사이드바, 화면 전환, 시트 |
| `Overview` · `CleanupView` · `TidyView` · `TrashView` · `PermissionsView` · `SourceViews` · `Theme` | 화면과 공용 스타일 |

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
- `~/Library/Application Support/DachsHouse/tidy-log-v1.json`: 폴더 정리로 옮긴 파일의 원래 위치. 한 번 실행한 것이 한 묶음이고 최근 20묶음을 남긴다. '되돌리기'는 마지막 묶음부터 돌려놓는다.
- UserDefaults: `houseAppearance`, `appFolders`, `projectFolders`, `skipMoveToApplications`(옮기기 안내에서 "다시 묻지 않기"), `appListWidth`(설치 앱 목록 너비), `tidySettings`(폴더 정리 설정과 분류 규칙. JSON. 필드마다 따로 기본값으로 돌아가서 하나가 깨져도 나머지는 남는다)

## 작업 규칙

- **자동으로 파일을 훑지 않는다.** 앱이 주기적으로 하는 일은 여유 공간 확인(1시간)과, 배포본의 업데이트 확인(실행할 때와 하루에 한 번. 피드만 읽는다)뿐이다. 예외는 사용자가 직접 켠 자동 분류 하나다(`autoSortIfDue`). 꺼져 있는 것이 기본이고, 켜면 여유 공간을 확인할 때 주기가 됐는지 보고 분류할 폴더 바로 아래만 읽는다. 폴더 측정은 새로 고침을 누를 때만, 빌드 캐시 검사는 검사 시작을 누를 때만 한다. 검사 결과는 다시 검사할 때까지 남긴다.
- 파일을 읽는 일은 `Task.detached`에서 하고, 결과만 메인 액터에서 반영한다.
- Swift 5 모드, macOS 14 타깃, Command Line Tools만으로 빌드되어야 한다. 뷰 상태는 `@State` 대신 `@HouseState`를 쓴다.
- 화면 문구는 한국어, 코드 주석과 커밋 메시지는 영어. 주석은 이유가 코드에 안 보일 때만 쓴다.
- 정리 규칙을 바꾸면 `Tests/Checks.swift`에 검사를 추가한다. **지워야 할 것을 찾는지와 남겨야 할 것을 남기는지를 둘 다** 확인한다.
- 사용자가 보는 동작이 바뀌면 `README.md`도 고친다. README는 사용자용이다. 구현 설명은 여기와 `.claude/rules/`에 둔다.
- 번들 ID `com.bananapanya.dachshouse`는 `Info.plist`와 `Files.swift`에 있다. **배포한 뒤에는 바꾸지 않는다.** 사용자의 권한과 설정이 초기화된다.

## 배포

1. `Resources/Info.plist`의 `CFBundleShortVersionString`과 `CFBundleVersion`을 올린다. `CFBundleVersion`이 그대로면 설치된 앱이 새 버전을 알아채지 못한다.
2. 커밋하지 않은 변경이 없는지 확인하고 `bash release.sh`를 실행한다. 공개하지는 않는다.
3. `release.sh`가 끝에 보여 주는 명령을 그대로 실행해 zip과 `appcast.xml`을 한 릴리스에 올린다. **공개하는 순간 설치된 앱이 업데이트를 받기 시작한다.** 명령 뒷부분의 `gh workflow run`이 사이트의 다운로드 페이지를 바로 갱신한다. 빠뜨리면 하루에 한 번 하는 확인 때 바뀐다.

- 업데이트 주소(`SUFeedURL`)는 사이트의 `public/_redirects`를 거쳐 최신 GitHub 릴리스의 `appcast.xml`로 간다. 이 주소는 설치된 앱 안에 들어 있다. 옮기면 이전 버전이 업데이트를 못 찾는다.
- 공증은 키체인의 notarytool 프로필 `dachsniff`를 쓴다(`NOTARY_PROFILE`로 바꾼다). 업데이트 서명 키는 로그인 키체인의 Sparkle 항목 `bananapanya`다. 둘 다 레포에 두지 않는다.
- Sparkle은 `release.sh`에 버전과 체크섬을 고정해 두고 내려받는다. `build/`에만 둔다.
- 릴리스에는 zip(업데이트용, `appcast.xml`이 가리킨다)과 DMG(사이트 다운로드용) 둘이 올라간다. DMG 창 모양은 `Installer/settings.py`, 배경은 `Installer/background.swift`로 그린 `background.tiff`다. 아이콘 위치는 두 파일이 같아야 한다. DMG를 만드는 dmgbuild는 `Installer/requirements.txt`에 버전을 고정하고 `build/dmgbuild`에 설치한다.

## 그림

- 마스코트: 원본과 생성 지시문은 `Artwork/poses/`, 앱에 들어가는 축소본은 `Resources/Dachs-*.png`. 설명은 [Resources/Artwork.md](Resources/Artwork.md).
- README 그림은 `docs/images/`에 라이트·다크 한 쌍으로 둔다. 실제 화면 뷰에 예시 데이터를 넣고 `NSHostingView.cacheDisplay`로 그렸다. **실제 Mac의 앱·프로젝트 이름이 보이는 캡처를 올리지 않는다.** 공개 레포다.
