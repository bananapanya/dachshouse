# DachsHouse 개발 안내

Mac 상태를 살펴보고 메모리, 저장 공간, 배터리를 관리하는 macOS 앱. SwiftUI. 소스 빌드에는 외부 의존성이 없고, 배포본에만 Sparkle(자동 업데이트)이 들어간다. 화면은 한국어.

사용자 파일을 옮기는 앱이다. **정리 코드를 고치기 전에 [.claude/rules/cleanup.md](.claude/rules/cleanup.md)를, 화면을 고치기 전에 [.claude/rules/ui.md](.claude/rules/ui.md)를 읽는다.**

## 명령

```sh
./build.sh                 # build/DachsHouse.app 생성 (현재 CPU 아키텍처, Developer ID가 있으면 그것으로 서명)
open build/DachsHouse.app
./test.sh                  # 전체 검사. 성공하면 항목별 PASS 출력
./test.sh --windows        # 위 검사 + 로그인한 데스크톱에서 창 상태, 여러 위젯의 측정 주기, 레이아웃·스킨별 크기 검사
./test.sh --audit          # 위 검사 + 현재 Mac의 앱·AI 파일·남은 파일 수 집계 (읽기 전용). --names를 더하면 남은 파일의 이름과, 설치된 앱에 도우미·매니페스트·웹 캐시로 연결한 경로도 출력한다
bash release.sh            # 배포본. Apple에 공증을 요청하고 build/release/files에 올릴 파일을 만든다
```

- Xcode 프로젝트도 Package.swift도 없다. `build.sh`는 `Sources/*.swift`를 모두 컴파일한다.
- `test.sh`는 `HOUSE_TESTS`를 정의하고 화면을 포함한 `Sources/*.swift`와 `Tests/*.swift`를 함께 컴파일한다. 별도 시작점이 있는 `WindowChecks.swift`는 `--windows`로 실행한다. 검사가 그림을 현재 폴더 기준으로 읽으므로 레포 최상위에서 실행한다.
- 실행 중인 앱은 빌드해도 바뀌지 않는다. 끄고 다시 연다.
- Developer ID 인증서가 없는 Mac에서는 ad-hoc으로 서명한다. 그때는 다시 빌드하면 전체 디스크 접근 권한을 다시 켜야 할 수 있다.

## 구조

| 파일 | 맡은 일 |
| --- | --- |
| `HouseApp.swift` | 앱 시작점과 측정 시작(`start()`), 장면 대신 측정 객체를 쥐는 `HouseScenes`와 항목별 표시(`MenuFace`), 메뉴와 단축키, GitHub·후원 주소(`ProjectLink`) |
| `HouseDelegate.swift` · `WindowVisibility.swift` | 시작 시 알림 등록과 이동 예약, 마지막 창을 닫거나 파일을 옮기는 중에 종료할 때의 동작, 창과 팝업의 실제 표시 상태 |
| `Memory.swift` · `MemoryMonitor.swift` | Mach CPU·메모리 통계, 압력, 스왑, 이력, 임계값 알림 |
| `Diagnostics.swift` · `DiagnosisView.swift` | 30초 진단, 압력 상승·CPU 부하·스왑 변화 기록, 실행별 메모리 추적 |
| `Reports.swift` · `ReportsView.swift` | macOS 진단 보고서(`DiagnosticReports`) 읽기와 앱·구성 요소·그 밖의 프로세스 구분, 진단의 오류 기록 탭, 활동 기록용 묶음 |
| `SpaceHistory.swift` · `SpaceView.swift` | 직전·1일·7일·30일 비교, 급증 기준, 추천 폴더 |
| `WidgetBoard.swift` · `WidgetOptions.swift` · `WidgetEditor.swift` · `WidgetController.swift` | 여러 위젯의 설정과 배치, 미리보기, NSPanel별 표시 상태를 합산한 측정 |
| `WidgetData.swift` · `WidgetCharts.swift` · `WidgetSkin.swift` | 기존 측정값과 구간별 이력, 그래프·눈금·링, 스킨의 색·글꼴·배경 |
| `WidgetBars.swift` · `WidgetComparison.swift` | 구간별 극값과 현재 값의 막대 차트, 공통 시간축의 CPU·메모리 사용률 |
| `WidgetHealth.swift` · `WidgetPetFace.swift` · `WidgetEffects.swift` | 진단·주간·친구·심플 링, 유리 배경과 선택형 효과 |
| `Widget.swift` · `WidgetFaces.swift` · `WidgetMosaic.swift` · `WidgetDachs.swift` | 대시보드·모아보기·추이·링·풍경·시계·산책·미니 바, 기본 닥스의 동작 |
| `DachsCels.swift` · `DachsRunner.swift` · `Artwork/motion/BakeStride.swift` | 성장 단계별 2D 그림과 재생 순서, CPU에 연동한 달리기, 달리기 그림 제작 도구 |
| `WidgetReference.swift` | 최근 24시간 중 마지막 5분을 뺀 시스템 CPU·메모리 기록의 중앙값과 상위 구간 비교 |
| `Hardware.swift` · `HardwareView.swift` | 코어별 CPU와 코어 종류 묶음(`CoreLayout`), GPU 사용률(`IOAccelerator`), 디스크 읽기·쓰기(`IOBlockStorageDriver`), 내 Mac의 한 줄 표시(`HardwareStrip`) |
| `MemoryProcesses.swift` | 현재 사용자 프로세스의 메모리·CPU 측정, 앱별 하위 프로세스 집계(이미 끝난 하위 프로세스의 CPU를 더하고, `login`처럼 다른 계정의 프로세스가 사이에 있어도 잇는다), 종료 직전 동일 인스턴스 확인 |
| `MacView.swift` · `MemoryView.swift` · `MemoryList.swift` · `MemoryTrend.swift` | 내 Mac, 메모리 관리, 메뉴 막대, 앱 종료 확인, 추이와 CSV 저장 |
| `AppResources.swift` · `AppResourceSheet.swift` | 선택한 실행과 설치 경로 대조, 앱 본체·캐시 읽기, 공통 앱 상세 |
| `MenuOptions.swift` · `MenuBar.swift` · `MenuArt.swift` | 메뉴 막대 여섯 항목의 값·아이콘·그래프, 통합 항목에 모은 값(`parts`), 화면별 메뉴 막대 카드(`MenuItemCard`), 게이지·링·여러 값 이미지 |
| `MenuRunner.swift` | 메뉴 막대에서 달리는 그림. 항목과 그 복사본 위에 얹은 레이어, 얹지 못할 때 항목이 직접 그리기 |
| `Activity.swift` · `ActivityView.swift` | 시스템 변화와 정리·잠자기·발열 기록, 통합 메뉴용 최근 한 건과 화면별 기간·종류 필터 |
| `Network.swift` · `NetworkView.swift` | 인터페이스별 전송량 차이, 다운로드·업로드 추이와 팝업 |
| `AppTraffic.swift` | `nettop` 결과를 연결별로 비교해 앱별 전송량 합산. 주소는 해시로만 비교하고 남기지 않는다 |
| `Ports.swift` · `PortsView.swift` | 현재 계정이 연 TCP 포트(`lsof`), 종료 직전 동일 프로세스 확인과 종료 요청 |
| `Charts.swift` | 공통 시계열(`TrendLine`), 요약 카드의 작은 그래프(`Sparkline`), 증감 표시 |
| `CareCenter.swift` · `CareMetrics.swift` · `CareProbes.swift` · `UpdateCheck.swift` | 주간 집계와 여유 공간 경고, 선택한 진단 명령 및 설치 출처별 버전 확인 |
| `CareView.swift` · `CareToolsView.swift` | Mac 관리의 여덟 화면과 정리 확인창에서 함께 사용하는 백업 상태 |
| `Background.swift` · `BackgroundView.swift` | 현재 계정의 로그인 항목과 사용자 에이전트, 앱과 도우미, 잠자기 방지 요청 |
| `Awake.swift` · `AwakeView.swift` | 사용자가 켠 잠자기 방지(`IOPMAssertion`)와 시간·배터리·발열에 따른 해제, 잠자기 탭의 카드와 메뉴 팝업의 한 줄 |
| `Battery.swift` · `BatteryMonitor.swift` | 내장 배터리 정보와 상태, 잔량 이력, 알림, 충전 한도 변경 후 재확인 |
| `BatteryUsage.swift` · `BatteryView.swift` | 최근 방전 속도와 이전 구간 비교, 잠자기 전후 잔량, 배터리 화면과 팝업 |
| `Bridge.h` · `ChargeLimit.m` | Swift 연결 헤더와 선택적 PowerUI 연동. 지원하는 기기에서 메서드 형식과 허용값을 확인한 뒤 사용자가 고른 한도만 요청한다. |
| `HouseModel.swift` | 화면 상태 전부(`@MainActor`). 검사·이동·비우기를 백그라운드로 보내고 결과를 받는다 |
| `Files.swift` | 핵심 타입(`Layout`, `MacApp`, `Rule`, `Candidate`, `Stamp`, `Usage`), 앱 목록, 앱·AI 정리 규칙 |
| `DevCache.swift` | 빌드 캐시 규칙(`devRules`), 병렬 처리(`parallelMap`) |
| `ToolStorage.swift` · `ToolStorageView.swift` | 빌드 캐시 화면의 iOS 시뮬레이터·Ollama 모델 용량. `device.plist`와 매니페스트를 직접 읽고 표시만 한다 |
| `Placement.swift` | 앱 위치 분류(설치됨·설치 안 됨·빌드 사본·웹 바로가기), 서명의 App Group과 팀 ID(`signingFacts`), 앱 안의 번들 ID(`nestedIDs`)와 플러그인 ID(`pluginIDs`), 앱이 적어 둔 업데이트·IDE 폴더(`updateFolder`, `workspaceFolder`), 사용자 에이전트(`launchAgents`)와 실행 해제(`LaunchJobs`), 잔여 파일 규칙(`leftovers`) |
| `InstallSource.swift` | 설치 출처 판별, Homebrew Cask 목록, `runCommand` |
| `CaskRemoval.swift` | `brew uninstall` 실행(직접 또는 터미널) |
| `Disk.swift` | 용량 이력 저장, macOS가 더 확보할 수 있는 용량(`ReclaimableSpace`), **휴지통 이동과 직전 재확인(`moveToTrash`)**, 열린 파일 확인(`openFiles`, `openInside`) |
| `TrashBin.swift` | 휴지통 목록과 비우기(Finder에 AppleScript) |
| `Permissions.swift` | 지운 앱에 남은 권한 찾기(권한 DB 읽기 전용)와 초기화(`tccutil`) |
| `Updates.swift` | 자동 업데이트(Sparkle), 제목 막대의 새 버전 배지(`UpdateBadgeAccessory`), 설정의 업데이트 그룹. 소스 빌드에서는 확인하지 않는다 |
| `Relocation.swift` | 디스크 이미지·다운로드 폴더에서 실행하면 응용 프로그램 폴더로 옮기기(배포본만) |
| `Measure.c` | 폴더 크기와 가장 최근 수정 시각(`fts`) |
| `Tidy.swift` | 폴더 정리: 큰 파일(실제 차지한 용량), 중복 파일(SHA-256), 버전 찾기(`VersionMatcher`), 분류 규칙(`SortRule`: 조건 `RuleCondition` + 폴더 단계 `FolderSegment`), **이동 직전 재확인(`applyTidy`)**, 되돌리기 기록(`TidyLog`) |
| `MenuPet.swift` · `PetArt.swift` · `PetPortraits.swift` · `PetRun.swift` · `PetPicker.swift` | 메뉴 막대·위젯 친구의 품종과 털색, 포즈별 그림, 달리기, 고르는 화면 |
| `DachsStyle.swift` | 화면 머리의 닥스 그림과 모양 편집 |
| `Content.swift` · `Sidebar.swift` · `Navigation.swift` | 화면 전환과 시트, 사이드바, 화면 묶음과 단축키 |
| `Palette.swift` | 테마 색 셋(`HouseTheme`)과 테마별 색(`Tone`), 열린 창에 새 테마를 반영하는 `HouseTheme.apply` |
| `Overview` · `CleanupView` · `TidyView` · `TrashView` · `PermissionsView` · `SourceViews` · `Theme` | 화면과 공용 스타일 |

데이터 흐름:

```
Layout.*Rules() → [Rule] → Rule.item() → [Candidate] → 사용자가 선택 → ReviewSheet → Layout.moveToTrash()
   어디를 볼지              실제 파일 확인·크기 측정                          규칙을 다시 만들어 재확인 후 이동
```

`Layout`은 모든 경로의 출발점이다. `Layout(home:roots:temp:)`에 임시 폴더를 넣으면 실제 홈, Homebrew, Spotlight를 건드리지 않고 검사할 수 있다. `HouseModel`의 비동기 흐름은 `baseLayout`과 `scanTrash`를 바꿔 같은 방식으로 검사한다(`Tests/RefreshChecks.swift`).

## 저장하는 값

- 메뉴 표시 여부는 `dashboardMenu`, `cpuMenu`, `memoryMenu`, `diskMenu`, `batteryMenu`, `networkMenu`로 나누고, 모양은 `menuOptions`에 저장한다. 기존 `batteryPercent`와 `memoryMenuValue`는 그대로 쓴다. 통합 항목에 모은 값은 `menuOptions`의 `parts`(쉼표로 나눈 항목)와 `partStyle`이다. 모은 값이 있으면 통합 항목이 그 항목의 측정 주기를 따로 요청한다(`statusSampling`, 네트워크 `.status`). 꺼져 있던 통합 항목을 값을 모으면서 켰으면 `partsOnly`를 남기고, 값을 다시 나누면 통합 항목도 끈다.
- 메모리 설정과 최근 24시간의 시스템 수치, 사용자가 보호한 앱 이름과 번들 ID는 UserDefaults에 둔다. 개별 프로세스 측정값과 비교 기준은 저장하지 않는다.
- `widgetBoard`는 위젯별 고유 ID와 설정, 편집 중인 ID를 저장한다. 이전 `widgetOptions`는 첫 위젯으로 복원하고 창 위치 저장 이름 `DachsWidget`도 유지한다. 레이아웃이 없던 설정은 풍경, 새 사용자는 포슬린 대시보드에서 시작한다. 각 위젯의 위치는 NSWindow가 별도로 기억한다.
- `memoryDay`의 CPU 사용률은 이미 측정한 순간에만 채운다. 지표마다 서로 다른 5분 구간이 6개 이상 있어야 평소와 비교한다. CPU는 90초 안의 최근 세 값이 모두 90백분위수와 중앙값보다 20%p 높은 값을 넘을 때, 메모리는 90백분위수를 넘고 중앙값 대비 증가분이 전체 용량의 10% 이상일 때 강조한다. 이 비교는 위젯에서만 쓰고 알림을 보내지 않는다.
- `growthAlerts`는 사용자가 허용한 지속 증가 알림 설정이다. 실행 중인 앱의 추적 목록과 진단 기록은 메모리에만 둔다.
- `careWeek`는 7일간의 일별 메모리 압력·발열 최고 단계와 배터리 구간 합계, 마지막 방전 집계 시각을 저장한다. `spaceWarning`은 용량 경고 기준과 최근 알림을 보낸 볼륨의 크기를 보관한다. 디스크 변화량은 기존 기록에서 계산한다.
- 활동 기록은 기존 시스템 이력에 `houseEvents`의 정리·잠자기·발열 기록(최근 24시간 최대 512건)을 합친다. 발열 단계가 바뀌면 직전 30초 내 측정한 전체 CPU 값이 있을 때만 함께 저장한다. 앱 이름·PID·경로를 넣지 않는다. 앱별 CPU, 전송 속도, 로그인 항목 비교 기준은 메모리에만 둔다.
- 잠자기 방지는 옵션(`awakeMinutes`, `awakeDisplay`, `awakeFloor`)만 저장한다. 켜져 있던 세션은 저장하지 않아 앱을 다시 열면 꺼진 상태다. 해제 기록은 `houseEvents`의 `awake`(시작 시각과 이유)로 남는다.
- 배터리 설정과 최근 하루의 잔량·전원 연결 기록은 UserDefaults에 둔다. `BatteryPoint.startsSegment`는 앱 재실행이나 잠자기 복귀 등으로 중단된 측정의 첫 유효값을 표시한다. 방전 속도는 기존 기록에서만 계산한다. 충전 한도는 macOS가 관리하며 앱 시작 시 다시 쓰지 않는다.
- `~/Library/Application Support/DachsHouse/monitor-v1.json`(`start()`에서 읽기 전에는 저장하지 않는다): 용량 이력과 모니터링 폴더. 최근 하루는 모두, 그 전은 시간당 하나씩 32일 보관한다. 모니터링 폴더는 최근 두 번의 상세 목록과 하루 한 건의 전체 크기를 보관한다. 일부만 측정한 값은 장기 비교에서 뺀다.
  - 저장하는 타입에 필드를 더할 때는 **Optional**로 한다. 아니면 예전 기록을 못 읽는다(`Usage.newest` 참고).
  - 기록을 읽지 못하면 `historyReadable`이 꺼져 저장을 멈춘다. 원본을 덮어쓰지 않기 위해서다.
- `~/Library/Application Support/DachsHouse/tidy-log-v1.json`: 폴더 정리로 옮긴 파일의 원래 위치. 한 번 실행한 것이 한 묶음이고 최근 20묶음을 남긴다. '되돌리기'는 마지막 묶음부터 돌려놓는다.
- UserDefaults: `windowClosePolicy`(기본 `followMenu`, 항상 실행 `keepRunning`, 종료 `quit`), `houseAppearance`, `houseTheme`(테마 색. 모르는 값은 `walnut`), `appFolders`, `projectFolders`, `skipMoveToApplications`(옮기기 안내에서 "다시 묻지 않기"), `appListWidth`(설치 앱 목록 너비), `tidySettings`(폴더 정리 설정과 분류 규칙. JSON. 필드마다 따로 기본값으로 돌아가서 하나가 깨져도 나머지는 남는다)

## 작업 규칙

- **자동으로 파일을 훑지 않는다.** 여유 공간은 1시간마다, 내장 배터리는 전원 상태가 바뀔 때와 5분마다 확인한다. 배포본의 업데이트 확인은 실행할 때와 하루에 한 번 피드만 읽고, 자동 확인을 끄면 둘 다 하지 않는다. 파일 검사 예외는 사용자가 직접 켠 자동 분류 하나다(`autoSortIfDue`). 꺼져 있는 것이 기본이고, 켜면 `tick()` 호출 시 주기가 됐는지 보고 분류할 폴더 바로 아래만 읽는다. 폴더 측정은 새로 고침을 누를 때만, 빌드 캐시 검사는 검사 시작을 누를 때만 한다. 검사 결과는 다시 검사할 때까지 남긴다. 내 Mac에 복귀했을 때 5분 이상 지난 용량은 `refreshCapacityIfStale()`로 갱신한다. 이때 자동 분류를 실행하지 않는다.
- 측정, 메뉴 막대, 위젯, 알림, 자동 분류는 창의 `onAppear`가 아니라 첫 `body`에서 시작한다(`HouseApp.start()`). 로그인할 때처럼 macOS가 창 없이 앱을 되살리면 `onAppear`가 불리지 않는다.
- **장면(`HouseApp.body`)은 측정 객체를 읽지 않는다.** `HouseModel`과 세 모니터는 `HouseScenes`가 쥐고, 장면은 항목을 켜고 끄는 값이 바뀔 때만 다시 만든다. 장면이 측정값이 발행될 때마다 다시 만들어지면 SwiftUI가 메뉴 막대 여섯 항목을 모두 다시 설정하고, macOS는 그림이 같은 객체여도 항목과 화면별 복사본을 전부 다시 그린다. 복사본 하나를 그릴 때마다 SwiftUI가 그 항목을 두 번 더 설정한다. 여섯 항목을 켜 두면 CPU의 절반 가까이가 여기에 쓰였다.
  - 항목의 레이블은 자기 `MenuFace`만 읽는다. `HouseScenes.refresh()`가 표시가 바뀐 항목에만 알린다. 객체는 값을 바꾸기 전에 알리므로 다음 차례에 읽는다(`queue`). `MenuReadout`의 그림은 `MenuArt.stable`이 값이 같으면 같은 객체를 돌려줘서 비교가 된다.
  - 켜고 끄는 값(`show…Menu`, `hasBattery`)은 바뀌는 그 차례에 장면에 알린다. MenuBarExtra는 장면이 갱신될 때마다 항목의 표시 여부를 바인딩으로 되써서, 한 차례 늦게 알리면 방금 켠 항목이 도로 꺼진다. 표시 여부에 새 조건을 더하면 그 값도 `@Published`로 만들어 `HouseScenes`에 넣는다.
  - 창과 팝업이 모델에서 받는 값(닥스 나이, 화면 모드)은 `Housed`가 읽는다. 장면에서 `model.`을 읽지 않는다.
- 메뉴 막대의 달리기는 항목의 그림을 장면마다 바꾸지 않는다. macOS는 항목을 화면마다 여러 벌 복사해 두고 그림이 바뀔 때마다 모두 다시 그려서, 초당 12장만 바꿔도 코어의 4분의 1을 쓴다. `MenuRunner`가 항목에 이름만 있는 빈 그림을 두고, 항목과 복사본마다 레이어를 얹어 장면을 바꾼다.
  - 복사본은 문서에 없는 동작이라 위치·색·투명도를 macOS가 그린 결과에서 읽는다(`Trace`). 복사본을 모두 찾지 못하거나 얹은 결과가 세 번 어긋나면 항목이 직접 그린다.
  - 레이어가 화면에 실제로 보이는지는 앱이 알 수 없다. 그래서 눈으로 확인한 macOS(`MenuRunner.seen`, 지금은 27)에서만 레이어를 쓰고, 26 이하와 아직 확인하지 않은 새 macOS는 항상 직접 그린다. 새 macOS가 나오면 다른 화면을 쓰는 동안 흐려진 항목까지 확인한 뒤 `seen`을 넓힌다.
- 위젯 효과(`DecorationStage`)도 레이어로 움직인다. 모양을 한 번만 그리고 위치와 투명도를 Core Animation이 바꾼다. `TimelineView`와 `Canvas`로 초당 10번 다시 그리면 위젯 하나가 코어의 5%를 쓴다. 프레임 상한(`preferredFrameRateRange`)이 없으면 화면 주사율로 움직여 WindowServer의 부하가 커진다.
- 결과가 수천 줄인 목록은 체크 하나에도 화면 전체를 다시 계산한다. `body`에서 정렬하거나 같은 목록을 여러 번 거르지 않는다. 순서는 모델이 정해 두고(`LargeOrder.arrange`), 줄마다 비교하는 경로와 ID는 저장 프로퍼티로 둔다(`Candidate.id`, `MacApp.bundleKey`).
- `Ink`의 색은 그릴 때마다 `HouseTheme.current`를 읽는 동적 색이다. SwiftUI는 화면 모드가 바뀔 때만 색을 다시 계산하므로, 테마를 바꾸면 `HouseTheme.apply`가 창마다 반대 모드를 잠깐 지정해 레이아웃을 한 번 돌리고 그리기 전에 되돌린다. 뷰를 다시 만들지 않아 열린 시트와 입력이 남는다. `preferredColorScheme`으로 라이트나 다크를 요청한 창은 창의 모양을 무시하므로 그동안 요청 값(`HouseModel.scheme`)도 함께 뒤집는다. 시스템 모드에서 요청 값까지 뒤집으면 오히려 색이 남으니, 화면 모드와 창 종류별로 `./test.sh --windows`의 검사를 확인한다. `.id`로 다시 만들면 화면의 `onDisappear`와 `WindowVisibility`가 새 화면보다 늦게 불려 측정이 꺼질 수 있다.
  - 메뉴 막대 항목의 창은 건너뛴다. 테마 색을 쓰지 않고, `MenuRunner`가 그 창의 모양을 macOS가 그린 결과와 비교한다.
  - 위젯의 **앱 테마** 스킨(`WidgetSkin.house`)은 `WidgetCard`에서 테마와 화면 모드에 맞는 스킨으로 바꿔 넘긴다. `WidgetFace`와 그 아래 뷰는 `house`를 받지 않는다.
- 실행 중인 앱의 변화는 `NSWorkspace.runningApplications`의 KVO로 받는다. 메뉴 막대에만 있는 앱은 실행·종료 알림을 보내지 않는다.
- 파일을 옮기거나 되돌리는 중에 종료하면 기록까지 남긴 뒤 종료한다(`mustFinish`). `.terminateLater`를 쓰지 않는다. 업데이트처럼 메인 큐에서 종료를 요청하면 AppKit이 그 자리에서 기다려 이동이 끝났다는 결과를 받지 못하고 앱이 멈춘다. 시트가 열려 있으면 AppKit이 종료 요청을 무시하므로 `NoticeSheet`만 종료를 막지 않게 했다. 입력이 있는 시트는 그대로 막는다.
- 내 Mac, 앱 상세, 메모리의 앱 관리·내 프로세스 탭, 백그라운드의 실행 중 탭, Mac 진단, 메모리 팝업이 보일 때 앱별 측정이 필요하다. 화면을 가리면 앱별 알림이나 정밀 진단(2초), 시작 부하 측정(60초 동안 약 5초마다), 직접 추적한 앱(약 1분)이 있는 경우에만 주기적으로 사용자 프로세스를 조회한다. 압력이 상승하면 당시 상위 앱을 한 번 기록한다.
- 기본 메모리 측정은 300초마다, CPU·메모리 메뉴와 상태 닥스는 15초마다, 아이콘 없이 알림만 켜면 30초마다 실행한다. 디스플레이가 꺼졌거나 다른 계정이 앞에 있으면(`unseen`) 메뉴 막대를 위한 15초 주기와 메뉴·위젯용 네트워크 측정을 쉬고, 다시 보이면 바로 읽는다. `MemoryMonitor.refreshing`은 누가 기다리는 읽기(요청한 새로 고침, 첫 측정)에만 발행하고, 타이머 측정은 발행하지 않는 `sampling`으로 구분한다. 주간 외의 위젯이나 위젯 편집의 미리보기(`widgetPreview`)가 보이면 약 5초마다 시스템 CPU와 메모리를 확인한다. 위젯이나 상태 닥스만으로는 주기적인 프로세스 조회를 시작하거나 앱별 조회 주기를 단축하지 않는다.
- 코어별 CPU, GPU, 디스크 읽기·쓰기(`HardwareCounters`)는 내 Mac이나 Mac 진단이 보일 때와 30초 진단 중에만 기존 측정 주기에 맞춰 읽는다(`needsHardware`). 메뉴 막대, 위젯, 알림만으로는 읽지 않고, 값을 저장하지 않는다.
  - 코어 종류는 장치 트리의 `cluster-type`과 `hw.perflevelN`이 서로를 가리키지 않아 코어 수로 맞춘다. 수가 같으면 글자로 macOS가 알려 준 종류 중 하나를 고른다. `E`는 효율, `P`는 그보다 빠른 종류(성능 또는 슈퍼)다. 빠른 종류가 둘이거나 맞는 종류가 없어 이름을 정할 수 없으면 한 묶음으로 보여 준다. 추측한 이름을 붙이지 않는다.
  - 디스크 이미지(`Virtual Interface`)는 그 이미지가 든 디스크의 읽기·쓰기와 겹치므로 더하지 않는다. 측정 사이에 연결하거나 뺀 디스크는 그 구간에서 뺀다.
- 네트워크는 해당 화면·연결 품질·팝업 또는 통합 팝업이 보이면 약 2초, 전용 메뉴나 통합 항목에 모은 네트워크 값, 네트워크 위젯 또는 그 미리보기가 보이면 약 5초, 나머지는 중지한다. 5Gb/s 이상으로 연결되면 32비트 카운터가 한 주기 안에 한 바퀴 돌 수 있어 더 짧게 읽는다(`TransferCounters.longestInterval`). 앱별 전송량(`nettop`)은 네트워크 화면이 보일 때만 같은 주기로(짧아진 주기에서도 약 2초보다 자주 읽지 않는다) 읽고, 화면을 벗어난 동안의 전송은 더하지 않는다. 로그인 항목, 열린 포트, 잠자기 방지 요청은 탭을 열거나 새로 고칠 때 읽는다. 시작 부하 측정을 선택해도 로그인 항목을 한 번 조회한다.
- macOS 진단 보고서는 오류 기록 탭과 활동 기록을 열거나 새로 고칠 때만 읽는다(`refreshReports`). 읽기만 하고 옮기거나 지우지 않는다. 앱 이름이 들어 있어 저장하지 않으며, 위젯과 통합 메뉴가 쓰는 `.latest` 범위에 넣지 않는다. `is_simulated` 보고서는 프로세스가 살아남은 오류라 종료로 세지 않는다. 형식을 모르는 값은 비워 둔다.
- 시뮬레이터와 Ollama 모델은 전용 명령이 휴지통 없이 지우므로 `Rule`·`Candidate`로 만들지 않는다. 용량은 빌드 캐시 검사 때만 재고, 삭제 명령은 ID와 이름을 확인한 뒤 복사만 한다. 실행 여부는 `device.plist`의 `state`가 아니라 `launchd_sim` 프로세스로 판단하고, 확인하지 못하면 실행 중으로 본다.
- `ReclaimableSpace`는 `refreshCapacity()`에서만 읽고 저장하지 않는다. 여유 공간·기록·알림·위젯은 계속 `systemFreeSize`를 쓴다. 지원하지 않는 볼륨은 0을 돌려주므로 확인 불가로 보고 숨긴다.
- 휴지통 목록은 화면에 들어올 때와 비우기 확인 창을 열 때 다시 읽는다. 바뀌지 않은 항목은 앞서 잰 크기를 다시 쓰고(`TrashBin.scan(_:known:)`), 새로 고침을 누르면 모두 다시 잰다. 읽는 동안에는 비울 수 없다(`canEmptyTrash`).
- `sfltool dumpbtm`은 실행할 때마다 관리자 암호를 묻는다. 사용자가 **등록 항목 읽기**를 누를 때만 실행하고(`refreshLogin(readRegistered:)`), 그 결과를 앱이 켜져 있는 동안 재사용한다. 탭 열기·새로 고침·시작 부하 측정은 사용자 에이전트만 다시 읽는다.
- 저장 공간 메뉴나 상태 닥스를 켜거나 위젯이 보이면 5분 주기로 용량만 확인한다. 앱 상세에서 선택한 앱의 크기는 열 때와 다시 측정할 때만 읽는다. `measureApp`에서는 전체 앱 탐색이나 정리 후보 선정을 시작하지 않는다. 같은 번들 ID의 사본이 있으면 캐시가 공유될 수 있다고 안내한다.
- 앱 종료와 강제 종료는 `MemoryQuitSheet`를 거친다. 응용 프로그램 상세의 종료 버튼(`AppQuitButton`)도 같다. 종료 전에 PID, 시작 시각, 번들 ID와 경로, 종료 보호 상태를 다시 확인한다. 강제 종료는 한 번에 한 앱만 허용한다.
- 잠자기 방지는 사용자가 켠 동안에만 `IOPMAssertion` 하나를 든다. 시간이 끝나거나, 발열이 '높음' 이상이거나, 배터리 사용 중 잔량이 하한 이하면 스스로 해제한다(`AwakeSession.ending`). 전원 상태나 잔량을 읽지 못하면 그 조건으로는 해제하지 않는다. 종료 타이머는 Mac이 잠든 시간을 세지 않으므로 `update()`가 부를 때마다 다시 맞춘다. 배터리 측정 주기를 바꾸지 않고 `BatteryMonitor`가 이미 읽은 값만 쓴다.
  - 뚜껑을 덮었을 때의 잠자기는 막지 않는다. 권한 없이 막는 길은 문서에 없는 `kPMSetClamshellSleepState` 하나인데, 커널이 이 값을 하나만 두고 powerd도 외부 디스플레이의 클램셸 모드와 잠자기 전후에 같은 값을 쓴다. 앱이 값을 되돌리면 클램셸 모드로 쓰던 Mac이 잠들 수 있고, 잠자기에서 깨면 powerd가 앱의 값을 덮어쓴다. 넣으려면 외부 디스플레이가 있을 때와 없을 때 실제로 뚜껑을 덮어 확인한다.
  - 검사는 `AwakePower`를 바꿔 넣어 실제 Mac의 잠자기를 건드리지 않는다.
- 열린 포트의 종료는 앱과 시스템 서비스가 아닌 프로세스에만 `SIGTERM`으로 요청한다(`ListeningPort.stop`). 직전에 PID·시작 시각·경로·포트를 다시 확인하고, 강제 종료는 넣지 않는다.
- 명령줄 도구의 출력에서 경로나 이름을 읽을 때는 `utf8Environment`를 넘긴다. Finder에서 실행한 앱에는 로캘이 없어 한글이 `\xeb…`로 바뀌어 나온다.
- 파일을 읽는 일은 `Task.detached`에서 하고, 결과만 메인 액터에서 반영한다.
- Swift 5 모드, macOS 14 타깃, Command Line Tools만으로 빌드되어야 한다. 배포본은 유니버설이지만 `LSRequiresNativeExecution`으로 Rosetta 실행을 막는다. Rosetta에서는 `vm_page_size`와 `mach_absolute_time` 단위가 달라 메모리와 앱별 CPU가 틀린다. 뷰 상태는 `@State` 대신 `@HouseState`를 쓴다.
- 화면 문구는 한국어, 코드 주석과 커밋 메시지는 영어. 주석은 이유가 코드에 안 보일 때만 쓴다.
- 정리 규칙을 바꾸면 `Tests/Checks.swift`에 검사를 추가한다. **지워야 할 것을 찾는지와 남겨야 할 것을 남기는지를 둘 다** 확인한다.
- 사용자가 보는 동작이 바뀌면 `README.md`도 고친다. README는 사용자용이다. 구현 설명은 여기와 `.claude/rules/`에 둔다.
- **Dachs 앱 공통 규격**: 새 버전 배지는 메인 창 제목 막대 오른쪽 끝의 알약(`새 버전 {v}`, 누르면 Sparkle 업데이트 창)이다. 배지가 보이는 동안 Dock 아이콘에도 `↑`를 붙인다(Dachsniff와 같다). 이 버전 건너뛰기를 고르면 둘 다 내린다. 업데이트 확인은 앱 메뉴 `DachsHouse에 관하여` 바로 아래와 설정 › 일반 › 업데이트(자동 확인 토글 · 지금 확인 · 현재 버전 상태 한 줄) 두 곳에 둔다.
  - 정보 창 링크는 웹사이트 · GitHub · 문의(이슈) · 후원하기 순서로 고정한다. 도움말 메뉴는 사용 설명서 · 웹사이트 · GitHub · 구분선 · 문제 신고 및 기능 제안 · 후원하기, 앱 고유 항목(이메일 문의)은 그 뒤에 둔다.
- 번들 ID `com.bananapanya.dachshouse`는 `Info.plist`와 `Files.swift`에 있다. **배포한 뒤에는 바꾸지 않는다.** 사용자의 권한과 설정이 초기화된다.

## 배포

1. `Resources/Info.plist`의 `CFBundleShortVersionString`과 `CFBundleVersion`을 올린다. `CFBundleVersion`이 그대로면 설치된 앱이 새 버전을 알아채지 못한다.
2. 모두 커밋하고 push한 뒤 `bash release.sh`를 실행한다. 공개하지는 않는다. 커밋하지 않은 소스가 있으면 멈춘다. 공개 명령은 지금 커밋에 태그를 붙이며, push하지 않은 커밋이면 GitHub가 거절한다.
3. `release.sh`가 끝에 보여 주는 명령을 그대로 실행해 zip과 `appcast.xml`을 한 릴리스에 올린다. **공개하는 순간 설치된 앱이 업데이트를 받기 시작한다.** 명령 뒷부분의 `gh workflow run`이 사이트의 다운로드 페이지를 바로 갱신한다. 빠뜨리면 하루에 한 번 하는 확인 때 바뀐다.

- 업데이트 주소(`SUFeedURL`)는 사이트의 `public/_redirects`를 거쳐 최신 GitHub 릴리스의 `appcast.xml`로 간다. 이 주소는 설치된 앱 안에 들어 있다. 옮기면 이전 버전이 업데이트를 못 찾는다.
- 공증은 키체인의 notarytool 프로필 `dachsniff`를 쓴다(`NOTARY_PROFILE`로 바꾼다). 업데이트 서명 키는 로그인 키체인의 Sparkle 항목 `bananapanya`다. 둘 다 레포에 두지 않는다.
- Sparkle은 `release.sh`에 버전과 체크섬을 고정해 두고 내려받는다. `build/`에만 둔다.
- 릴리스에는 zip(업데이트용, `appcast.xml`이 가리킨다)과 DMG(사이트 다운로드용) 둘이 올라간다. DMG 창 모양은 `Installer/settings.py`, 배경은 `Installer/background.swift`로 그린 `background.tiff`다. 아이콘 위치는 두 파일이 같아야 한다. DMG를 만드는 dmgbuild는 `Installer/requirements.txt`에 버전을 고정하고 `build/dmgbuild`에 설치한다.

## 그림

- 마스코트: 원본과 생성 지시문은 `Artwork/poses/`, 앱에 들어가는 축소본은 `Resources/Dachs-*.png`. 설명은 [Resources/Artwork.md](Resources/Artwork.md).
- 추가 포즈와 위젯 배경은 [생성 지시문](Artwork/widgets/prompts.md)을 참고한다. 스킨 배경은 `Resources/Skin-*.jpg`에서 읽는다.
- README 그림은 `docs/images/`에 라이트·다크 한 쌍으로 둔다. 실제 화면 뷰에 예시 데이터를 넣고 `NSHostingView.cacheDisplay`로 그렸다. **실제 Mac의 앱·프로젝트 이름이 보이는 캡처를 올리지 않는다.** 공개 레포다.
