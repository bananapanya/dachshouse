---
paths:
  - "Sources/HouseApp.swift"
  - "Sources/Content.swift"
  - "Sources/Overview.swift"
  - "Sources/CleanupView.swift"
  - "Sources/TrashView.swift"
  - "Sources/PermissionsView.swift"
  - "Sources/SourceViews.swift"
  - "Sources/Theme.swift"
---

# 화면 규칙

## 스타일

기본은 크림색 라이트와 월넛색 다크. 사용자가 테마 색(`HouseTheme`)을 바꾸면 `Ink`의 색이 모두 그 테마의 값으로 바뀐다. 공용 스타일은 `Theme.swift`, 테마별 색은 `Palette.swift`에 있다. 새로 만들기 전에 먼저 찾아본다.

| 쓸 것 | 용도 |
| --- | --- |
| `Ink.accent` / `Ink.clay` | 강조 / 주의·증가 |
| `Ink.paper` / `Ink.card` / `Ink.active` | 바탕 / 카드 / 버튼·선택 배경 |
| `.panelStyle()` | 카드 테두리와 바탕. 목록처럼 안쪽 여백을 직접 정할 때 |
| `.cardStyle()` | 여백 16의 카드. 일반 카드는 이것만 쓴다 |
| `.heroStyle(height:)` | 상태 화면 맨 위의 단색 요약 띠 |
| `FactRow` · `QuietLink` | 띠 안의 이름과 값 한 줄, 테두리 없는 이동 링크 |
| `.listHeader()` | 스크롤 목록의 열 제목. `Section`의 `header`에 넣고 `pinnedViews`로 고정한다 |
| `SectionTitle` · `MeasuredLabel` · `BigValue` | 목록 위 제목, 측정 시각(새로 고침 옆), 큰 숫자와 단위 |
| `TrendLine` · `Sparkline` · `ChangeBadge` | 시계열, 요약 카드의 작은 그래프, 증감 |
| `MenuItemCard(metric:)` | 상태 화면의 메뉴 막대 설정. 화면마다 따로 만들지 않는다 |
| `Ink.cpu` · `.memory` · `.disk` · `.battery` · `.download` · `.upload` | 측정값별 색. 카드·요약·팝업·그래프가 같은 색을 쓴다 |
| `ActionStyle(primary:)` | 버튼. 주 동작만 `primary` |
| `RevealButton(url:)` | 목록의 Finder에서 보기 버튼 |
| `PageTitle` | 화면 제목과 한 줄 설명 |
| `EmptyBlock(pose:)` | 빈 화면 |
| `SniffingProgress` | 검사 중 |

- 꾸밈을 더하지 않는다. 그라데이션, 제목 앞 아이콘, 화면마다 놓는 마스코트, 둥근 숫자 글꼴을 쓰지 않는다. 닥스는 내 Mac의 띠와 빈 화면에만 둔다.
- 같은 값을 한 화면에 두 번 보여 주지 않는다. 버튼만 봐도 아는 설명은 쓰지 않는다.
- 열 제목을 `ScrollView` 밖에 두지 않는다. 스크롤 막대를 항상 표시하는 Mac에서 값과 어긋난다.
- 화면에는 `Ink`의 색을 쓴다. 테마와 상관없는 색을 더할 때는 `Color(light:dark:)`로 라이트와 다크 값을 함께 정한다. 테마를 따라야 하는 색은 `Tone`에 역할을 더하고 테마마다 두 값을 넣은 뒤 `Tests/PaletteChecks.swift`에 대비 검사를 더한다.
- 화면 모드 선택은 `preferredColorScheme`과 `NSApp.appearance`에 같이 적용된다. 하나만 바꾸면 메뉴나 선택 창이 다른 모드로 뜬다.
- 움직이는 그림은 `accessibilityReduceMotion`을 따른다.
- 최소 창 크기는 940×590.
- 그림만 있는 버튼에는 이름(`accessibilityLabel`)을 붙인다. 메뉴 막대 항목의 이름은 그림에 직접 넣는다(`MenuArt.named`). SwiftUI의 `accessibilityLabel`은 메뉴 막대 항목까지 전달되지 않는다.

## 문구

- 할 일과 결과를 쉬운 말로 쓴다. 되돌릴 수 없는 일은 그렇다고 적는다.
- 문장은 `~합니다`, 안내는 `~하세요`로 쓴다. 오류 메시지도 같다. 제목과 상태는 `검색 결과 없음`처럼 명사로 끝낸다.
- 못 읽은 값을 0으로 보여 주지 않는다. 일부만 읽었으면 용량 뒤에 `+`를 붙인다(`Usage.text`).
- 날짜는 `dayTime`, 용량은 `diskText`, 경로는 `shortPath`로 표시한다.

## 확인 창

- 휴지통 이동은 `ReviewSheet`, Homebrew 제거는 `CaskSheet`, 비우기는 `EmptyTrashSheet`, 권한 지우기는 `PermissionSheet`, 폴더 정리는 `TidySheet`를 거친다. 건너뛰는 길을 만들지 않는다.
- 예외는 자동 분류 하나다. 켤 때 확인 창에서 무엇을 하는지 알리고, 그 뒤로는 확인 없이 옮긴다. 휴지통에는 넣지 않는다.
- 분류 규칙은 메뉴에서 고른 조건과 평범한 단어·숫자로만 만든다. 사용자에게 정규식이나 패턴 문법을 요구하지 않는다.
- 단어 목록은 `WordsField`(칩)로 받는다. 하나씩 치지 않아도 되게 분류할 폴더의 파일 이름·사이트·태그에서 자주 나온 단어를 고르거나(`WordSuggestions`), 목록을 통째로 붙여 넣을 수 있다. 치던 단어도 바로 규칙에 들어가서 저장할 때 사라지지 않는다.
- 되돌릴 수 없는 버튼에 `.defaultAction`을 주지 않는다. 비우기 창에서 Return은 취소다.
- 저장하지 않은 입력이 있는 시트는 `Content`에 둔다(`editingRules`). 화면에 붙이면 단축키로 화면을 바꿀 때 입력과 함께 닫힌다.
- 시트 안에서 거절할 때는 `NSAlert`를 쓴다. `Notice`는 그 시트가 닫힐 때까지 보이지 않는다.

## 화면을 추가할 때

1. `HouseModel.swift`의 `Page`에 이름과 아이콘을 넣는다. 정리 목록이면 `scans`에도 넣는다.
2. 정리 목록이면 `HouseModel.scan`에 규칙을 연결하고, 자동으로 검사해도 될 만큼 가벼운지 정한다(`switchPage`).
3. `Content.swift`의 화면 `switch`에 뷰를 넣는다.
4. `HouseApp.swift`에 ⌘숫자 단축키를 넣는다.
5. `README.md`의 화면 표에 한 줄 더한다.

## 마스코트를 추가할 때

줄인 PNG를 `Resources/Dachs-이름.png`로 넣고 `Theme.swift`의 `Pose`에 이름을 더한다. `build.sh`가 `Dachs-*.png`를 앱에 복사한다.
