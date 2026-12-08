---
paths:
  - "Sources/Files.swift"
  - "Sources/Disk.swift"
  - "Sources/DevCache.swift"
  - "Sources/Placement.swift"
  - "Sources/InstallSource.swift"
  - "Sources/CaskRemoval.swift"
  - "Sources/TrashBin.swift"
  - "Sources/Permissions.swift"
  - "Sources/Tidy.swift"
  - "Sources/HouseModel.swift"
  - "Sources/Measure.*"
  - "Tests/**"
---

# 정리 코드 규칙

확실하지 않으면 남긴다. 덜 지우는 것은 불편이고 더 지우는 것은 사고다.

## 반드시 지킬 것

1. **직접 삭제하지 않는다.** 사용자 파일은 `fm.trashItem`으로만 옮긴다. 예외는 사용자가 확인한 `brew uninstall`과 Finder의 휴지통 비우기 둘뿐이다. (앱 권한 초기화도 되돌릴 수 없지만 파일은 아니다. 아래 "권한" 참고.) 폴더 정리의 폴더 이동은 지우는 일이 아니어서 덮어쓰지 않는 이름 바꾸기로 한다. 아래 "폴더 정리" 참고.
2. **화면에서 넘어온 경로를 믿지 않는다.** `moveToTrash`는 이동 직전에 규칙을 새로 만들어 그 경로가 여전히 대상인지 확인한다. 새 `Origin`을 만들면 이 `switch`에도 넣는다.
3. **검사 후 바뀐 파일은 건너뛴다.** `Stamp`(장치, inode, 수정 시각, 종류)가 검사 때와 같아야 한다.
4. **심볼릭 링크를 따라가지 않는다.** `Stamp`는 `lstat`, 크기 측정은 `FTS_PHYSICAL | FTS_XDEV`, 대상 경로는 `physical()`을 통과해야 한다.
5. **확인에 실패하면 사용 중으로 본다.** `lsof`가 실패하면 열린 파일, `git`을 실행하지 못하면 커밋된 폴더로 취급한다.
6. **앱 본체를 못 옮기면 데이터도 남긴다.** 본체를 먼저 옮기고, 실패하면 그 앱의 나머지 항목을 모두 건너뛴다(`failedBundle`).

## 잠금

| 조건 | 코드 |
| --- | --- |
| 데이터의 주인 앱이 실행 중 | `Candidate.ownerID` |
| 그 경로 안의 앱이 실행 중 | `runsInside` |
| 24시간 안에 쓴 AI 기록 | `Candidate.recentUse` |
| 24시간 안에 바뀐 프로젝트 폴더(캐시 제외) | `Candidate.recentUse`, 이동 직전 다시 측정 |
| 프로세스가 열어 둔 AI 기록 | `openFiles` |

CLI 에이전트는 쓸 때마다 파일을 열고 닫는다. 지금 열려 있지 않다고 안 쓰는 파일은 아니어서 24시간 규칙이 따로 있다. 폴더의 수정 시각은 안쪽 파일이 바뀌어도 그대로라서 `Measure.c`가 가장 최근 시각을 따로 구한다.

## 앱 (`appRules`)

- 설정과 데이터는 번들 ID가 같은 사본끼리 공유한다. 빌드 사본이나 설치되지 않은 사본은 설치된 앱의 데이터를 가져가지 않고, 두 번 설치된 앱은 본체만 보여 준다.
- 목록에 없지만 macOS가 아는 사본(`unlistedCopies`)도 같다. 마운트한 설치 디스크 이미지처럼 설치 위치 밖이면 설치된 앱의 데이터를 막지 않고, 그 밖의 위치면 막는다(`outsideOwners`). 막으면 앱 정보에 그 경로를 보여 준다.
- Homebrew 앱은 본체를 목록에 넣지 않는다. `removeCask`가 따로 처리하고, 광범위한 `zap`은 쓰지 않는다.
- pkg로 설치했거나 제거 도구가 있는 앱(`source.manual`)은 본체를 목록에 넣지 않는다. 휴지통으로 옮기면 서비스와 드라이버가 남는다.
- 앱 이름과 같은 폴더는 다른 앱이 그 이름을 쓰지 않고 제작사 폴더(`vendors`)가 아닐 때만 연결한다.
- App Group 폴더는 다른 앱이 같은 그룹을 쓰지 않을 때만 연결한다.
- `/Library`의 root 소유 구성 요소는 보여 주기만 한다(`adminComponents`).
- 설치 안 됨·중복 탭에서 여러 앱을 고르면 본체만 옮긴다(`bodies`). 데이터는 다른 사본의 것일 수 있어 한 앱씩 볼 때만 고른다. 본체를 옮길 수 없는 앱(`bodyMovable`)과 실행 중인 앱은 고를 수 없다.

## 설치 출처 (`identifySource`)

위에서부터 먼저 맞는 것을 쓴다. 순서를 바꾸면 제거 방법이 바뀐다.

1. 시스템 볼륨 경로 → macOS 기본
2. Caskroom 링크가 가리키는 앱 → Homebrew
3. pkg ID가 Caskroom 영수증과 일치 → Homebrew
4. `_MASReceipt/receipt` → App Store
5. `pkgutil` 영수증 → 설치 패키지
6. Developer ID 서명 → 외부 배포
7. 그 외 → 출처 미확인

Cask의 제거 작업이 `quit`·`login_item`뿐이면 앱이 직접 실행하고, 그 밖의 작업이 있으면 터미널에서 실행한다(`Cask.attention`).

## 빌드 캐시 (`devRules`)

- 폴더 이름만으로 판단하지 않는다. `target`은 옆에 `pom.xml`이, `node_modules`는 옆에 `package.json`이 있어야 한다. `dist`는 근거가 없어 대상이 아니다.
- Git에 커밋된 파일이 있는 폴더, `.xcarchive`·`.ipa`가 든 Xcode 결과 폴더는 제외한다. 결과물이기 때문이다.
- 10MB 미만은 목록에서 뺀다(`HouseModel.scan`).

## AI 기록 (`aiRules`)

- 파일 이름이 세션 형식(UUID, `agent-`, `rollout-`)과 정확히 맞는 `.jsonl`(Codex는 `.jsonl.zst` 포함)만 다룬다. 계정, 설정, 상태 DB는 대상이 아니다.
- `CLAUDE_CONFIG_DIR`과 `CODEX_HOME`을 따른다.

## 잔여 파일 (`leftovers`)

- 설치됐거나 실행 중인 앱과 번들 ID가 이어지면 제외한다.
- 캐시·로그가 아닌 데이터는 같은 제작사의 앱이 하나라도 남아 있으면 제외한다. 캐시·로그는 보여 주되 주의 문구를 붙인다.
- 제작사 이름으로 된 캐시 폴더는 100MB 이상만 보여 준다.

## 권한 (`Permissions.swift`)

- 권한 DB(`TCC.db`)는 **읽기만 한다.** 지우기는 `tccutil reset All <번들 ID>`로만 한다.
- 번들 ID가 빠진 `tccutil reset`은 Mac의 모든 앱 권한을 지운다. ID는 반드시 `PermissionReset.arguments`를 통과시킨다.
- `tccutil`은 macOS가 앱을 찾을 수 있는 ID만 받는다. 앱을 지울 때는 **본체를 옮기기 전에** 실행하고, 이미 지운 앱은 같은 ID의 빈 앱을 잠깐 등록한다(`withStandIn`).
- `tccutil`은 지운 것이 없어도 성공을 돌려준다. DB를 다시 읽어 사라진 것만 지웠다고 말한다.
- 권한은 번들 ID에 붙는다. 사본이 하나라도 있으면 초기화하지 않는다.
- 경로로 된 항목은 `tccutil`로 지울 수 없어 시스템 설정을 열어 준다. `/Volumes/`는 연결이 끊긴 디스크일 수 있어 제외한다.
- 앱 없이 권한을 쓰는 서비스와 시스템 확장의 ID는 설치된 것으로 본다(`serviceNames`).

## 폴더 정리 (`Tidy.swift`)

정리 목록과 달리 사용자가 직접 만든 파일을 다룬다. 휴지통 말고 **이름 바꾸기(이동)** 도 한다.

- 이동은 `renameExclusive`(`renamex_np` + `RENAME_EXCL`)로만 한다. 있는 이름을 덮어쓰지 않고, 다른 디스크로 복사하지 않는다. 같은 이름이 있으면 `freeName`이 "이름 2"를 고른다.
- 이동 직전 `applyTidy`가 다시 확인한다. 켜 둔 폴더 안인지, `Stamp`가 같은지, 10분 안에 바뀌지 않았는지(`recent`), 열려 있지 않은지(`openFiles`), 그리고 아래 종류별 조건.
  - 중복: 남길 파일이 그대로 있고 **내용을 다시 해시해** 같아야 한다. 남길 파일이 함께 선택됐거나 바뀌었으면 그 묶음은 하나도 옮기지 않는다. 사본을 모두 버리는 길은 없다.
  - 버전: 남길 버전이 그대로 있고, 같은 폴더에서 같은 문서 이름(`VersionMatcher`)이어야 한다.
  - 분류: 지금 설정의 규칙으로 다시 계산한 옮길 곳이 검사 때와 같아야 한다.
- 다룰 수 있는 폴더는 `tidyRefusal`이 정한다. 홈 폴더 전체, 숨김 폴더, `~/Library`·`~/Applications`·음악·TV·사진 보관함은 안 된다. 홈 밖은 `/Volumes/`만 된다.
- 훑을 때 숨김 항목, 링크, 패키지(`.app` 등), `.git`이 있는 폴더, `node_modules`, 받는 중인 파일(`.download`, `.crdownload` 등)은 건너뛴다.
- 중복은 크기가 같은 것끼리 앞 64KB, 그다음 전체를 SHA-256으로 비교한다. 하드 링크 파일은 하나를 지워도 공간이 늘지 않아 뺀다. iCloud에만 있는 파일(`SF_DATALESS`)은 읽으면 내려받게 되므로 뺀다.
- 버전은 날짜를 버전 표시로 보지 않는다. "회의록 0105"와 "회의록 0112"는 다른 회의다. 사진·동영상·음악도 뺀다("IMG_0001 (1).jpg"는 다른 사진일 수 있다). 한글 이름은 NFD로 오므로 NFC로 바꿔 비교한다.
- 조건 없는 분류 규칙은 아무 파일도 고르지 않는다. 만들다 만 규칙이 전부를 옮기지 않게 하기 위해서다. 전부를 고르려면 "모든 파일" 조건을 넣어야 한다.
- 규칙은 위에서부터 보고 처음 파일을 놓는 규칙이 이긴다. 폴더 단계 중 하나라도 값이 없으면(이름에 날짜가 없는데 이름 속 날짜를 쓰는 경우 등) 그 규칙은 건너뛰고 다음 규칙으로 간다.
- 파일 이름·받은 사이트·태그에서 만든 폴더 이름은 `FolderSegment.clean`을 거친다. `/`와 `:`는 `-`로 바꾸고 앞의 점을 떼고 80자로 자른다. 이름의 일부는 구분자가 없으면 쓰지 않는다(파일 이름 전체가 폴더가 되지 않게).
- 자동 분류(`autoSort`)는 사용자가 켰을 때만 돈다. 옮기기만 하고 휴지통은 쓰지 않으며, 1시간 안에 바뀐 파일은 건드리지 않는다.
- 옮긴 것은 모두 `TidyLog`에 남긴다. 되돌릴 때는 옮긴 파일의 `Stamp`가 그대로이고 원래 이름이 비어 있을 때만 돌려놓는다.

## 검사

- `Tests/Checks.swift`는 실행 파일 하나다. `expect`가 처음 실패한 곳에서 멈춘다.
- 이동은 `moveToTrash(_:move:)`에, Homebrew는 `removeCask(_:execute:)`에 가짜 동작을 넣어 검사한다. 실제 휴지통은 검사가 직접 만든 파일로만 확인한다.
