<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/banner-dark.png">
    <img src="docs/images/banner-light.png" width="100%" alt="DachsHouse 닥스하우스. 맥에 쌓인 파일을 찾아 골라서 치우는 디스크 정리 앱">
  </picture>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-65432b?logo=apple&logoColor=white" alt="macOS 14 이상">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-cf8347?logo=swift&logoColor=white" alt="Swift와 SwiftUI">
  <a href="https://github.com/sponsors/splatoon-git"><img src="https://img.shields.io/badge/Sponsor-%E2%99%A5-b5651d?logo=githubsponsors&logoColor=white" alt="GitHub Sponsors로 후원하기"></a>
</p>

<p align="center">
  <a href="#할-수-있는-일">할 수 있는 일</a> ·
  <a href="#설치">설치</a> ·
  <a href="#안전하게-지우는-방법">안전하게 지우는 방법</a> ·
  <a href="#자주-묻는-질문">자주 묻는 질문</a> ·
  <a href="#후원">후원</a>
</p>

DachsHouse는 맥의 저장 공간을 살펴보고 안 쓰는 앱, 빌드 캐시, AI 대화 기록을 골라 휴지통으로 옮기는 앱입니다. 무엇을 지울지는 직접 고릅니다.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.png">
  <img src="docs/images/overview-light.png" alt="저장 공간 화면. 여유 공간과 24시간 사용량 그래프, 모니터링 중인 폴더의 크기 변화를 보여 준다.">
</picture>

<p align="center"><sub>저장 공간 화면입니다. 화면 속 수치와 폴더는 예시입니다.</sub></p>

## 할 수 있는 일

| 화면 | 단축키 | 하는 일 |
| --- | :---: | --- |
| **저장 공간** | ⌘1 | 여유 공간과 24시간 사용량을 보고, 폴더를 등록해 얼마나 커졌는지 확인합니다. |
| **설치 앱** | ⌘2 | 앱과 설정·캐시를 함께 정리합니다. 중복 설치된 앱, 다운로드 폴더에서 실행만 한 앱, 웹 바로가기도 구분합니다. 설치 안 됨·중복 탭에서는 여러 앱을 골라 본체만 한 번에 휴지통으로 옮길 수 있습니다. |
| **빌드 캐시** | ⌘3 | Xcode·Swift·Cargo·Gradle·Maven·Node의 빌드 결과와 의존성, 개발 도구 캐시를 프로젝트별로 찾습니다. |
| **AI 저장 공간** | ⌘4 | Claude와 Codex가 남긴 캐시, 로그, 대화 기록을 찾습니다. |
| **잔여 파일** | ⌘5 | 지운 앱이 남긴 것으로 보이는 파일, 실행할 앱이 사라진 자동 실행 항목, 카메라·손쉬운 사용 같은 권한을 찾습니다. |
| **폴더 정리** | ⌘6 | 다운로드·문서·바탕화면과 모니터링 폴더를 정리합니다. **중복 파일**은 내용이 똑같은 파일을 하나만 남기고 휴지통으로, **자동 분류**는 메뉴로 만든 규칙대로 흩어진 파일을 폴더로(조건: 종류, 이름, 이름 속 날짜, 크기, 수정·생성·받은 날, 받은 사이트, Finder 태그. 폴더: 이름에서 찾은 단어, 이름의 일부, 종류, 날짜 형식을 단계로 조립해 '거래처 › 문서 › 2026년 12월'처럼 만들고, 없는 폴더는 새로 만듭니다. 위에 있는 규칙이 먼저 적용됩니다. 거래처·프로젝트 이름 같은 단어는 폴더 속 파일 이름에서 자주 나온 것을 골라 넣거나 엑셀 열을 통째로 붙여 넣을 수 있습니다), **버전 정리**는 '보고서 v2', '보고서_최종' 같은 이전 버전을 백업 폴더나 휴지통으로 옮깁니다. 자동 분류는 1시간·6시간·하루마다 알아서 돌게 할 수 있고, 옮긴 파일은 '되돌리기'로 제자리에 돌려놓을 수 있습니다. |
| **휴지통** | ⌘7 | 버린 파일의 크기를 확인하고 비웁니다. |

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/cache-dark.png">
  <img src="docs/images/cache-light.png" alt="빌드 캐시 화면. 프로젝트별로 묶인 빌드 결과와 캐시를 골라 정리한다. 오늘 바뀐 프로젝트는 잠겨 있다.">
</picture>

<p align="center"><sub>빌드 캐시 화면입니다. 24시간 안에 바뀐 프로젝트 폴더는 잠깁니다.</sub></p>

라이트·다크 테마를 지원하고, [Dachsniff](https://github.com/bananapanya/dachsniff)가 설치되어 있으면 폴더를 Dachsniff로 엽니다.

## 설치

**[bananapanya.com에서 내려받기](https://bananapanya.com/apps/dachshouse/)**. 디스크 이미지를 열고 DachsHouse를 응용 프로그램 폴더로 끌어 놓으세요. 디스크 이미지나 다운로드 폴더에서 바로 열면 응용 프로그램 폴더로 옮길지 묻고, 이전 버전이 있으면 새 버전으로 바꿉니다. macOS 14 이상에서 쓸 수 있습니다. 새 버전이 나오면 사이드바에 표시되고, 누르면 설치합니다.

소스에서 직접 빌드할 수도 있습니다. Xcode Command Line Tools가 필요하고 외부 패키지는 내려받지 않습니다. 이렇게 만든 앱은 자동으로 업데이트되지 않습니다.

```sh
xcode-select --install   # 이미 설치했다면 건너뜁니다
git clone https://github.com/bananapanya/dachshouse.git
cd dachshouse
./build.sh
open build/DachsHouse.app
```

아래 권한은 해당 기능을 쓸 때만 필요합니다.

| 권한 | 필요한 때 | 켜는 곳 |
| --- | --- | --- |
| 전체 디스크 접근 | 휴지통 목록 보기, 지운 앱의 권한 찾기 | 시스템 설정 › 개인정보 보호 및 보안 › 전체 디스크 접근 권한 |
| Finder 제어 | 휴지통 비우기 | 처음 비울 때 뜨는 창에서 허용 |

## 안전하게 지우는 방법

- **휴지통으로만 옮깁니다.** 비우기 전에는 되돌릴 수 있습니다.
- **옮기기 전에 다시 확인합니다.** 고른 항목을 한 번 더 보여 주고, 검사한 뒤 바뀐 파일은 건너뜁니다.
- **쓰고 있는 것은 잠급니다.** 실행 중인 앱의 데이터, 열려 있거나 24시간 안에 쓴 대화 기록, 24시간 안에 바뀐 프로젝트 폴더가 해당합니다.
- **이름만 보고 고르지 않습니다.** 빌드 폴더는 빌드 도구가 남긴 파일로 판별하고, Git에 커밋된 폴더는 제외합니다.

> [!WARNING]
> **Homebrew 제거**, **휴지통 비우기**, **앱 권한 지우기**는 되돌릴 수 없습니다. 모두 확인 창을 거친 뒤에만 실행합니다.

앱은 설치한 방법에 맞춰 제거합니다.

| 설치 방법 | 제거 방법 |
| --- | --- |
| App Store, 웹에서 받은 앱 | 앱과 직접 고른 관련 파일을 휴지통으로 옮깁니다. |
| Homebrew | `brew uninstall --cask`를 실행합니다. 관리자 인증이 필요하면 터미널에서 진행합니다. |
| 설치 패키지(pkg), 전용 제거 도구가 있는 앱 | 제작사의 제거 도구를 안내합니다. |
| macOS 기본 앱 | 정보만 보여 줍니다. |

## 자주 묻는 질문

<details>
<summary><b>파일을 옮겼는데 여유 공간이 그대로예요.</b></summary>

휴지통을 비워야 공간이 늘어납니다. 비운 뒤에도 macOS가 공간을 정리하는 데 몇 분 걸릴 수 있습니다. 표시되는 용량은 추정치여서 실제로 늘어나는 공간과 다를 수 있습니다.
</details>

<details>
<summary><b>용량 뒤에 붙은 +는 무엇인가요?</b></summary>

권한이 없어 읽지 못한 파일이 있다는 뜻입니다. 실제 크기는 더 클 수 있습니다.
</details>

<details>
<summary><b>AI 대화 기록을 지우면 어떻게 되나요?</b></summary>

이 Mac에 저장된 원본이 휴지통으로 가므로 그 대화를 이어갈 수 없습니다. 서버에 저장된 대화는 그대로 남습니다.
</details>

<details>
<summary><b>잔여 파일은 전부 지워도 되나요?</b></summary>

아니요. 다른 도우미 프로그램이 쓰는 파일일 수 있으니 경로를 보고 고르세요.
</details>

<details>
<summary><b>지운 앱의 권한이 시스템 설정에 남아 있어요.</b></summary>

**잔여 파일 › 권한**에서 찾아 지울 수 있습니다. 파일 경로로 된 항목은 DachsHouse가 지울 수 없어 시스템 설정을 열어 드립니다. 앱을 지울 때 확인 창에서 **권한도 초기화**를 켜면 처음부터 남지 않습니다.
</details>

<details>
<summary><b>프로젝트나 앱이 목록에 없어요.</b></summary>

프로젝트는 홈의 `Work`, `Projects`, `Developer`, `dev`, `Code`, `src`, `repos`, `Documents/GitHub`에서 찾습니다. 다른 위치는 **프로젝트 폴더 추가**로, 앱은 **검색 폴더 추가**로 등록하세요. 10MB보다 작은 빌드 캐시는 표시하지 않습니다.
</details>

<details>
<summary><b>측정 기록은 어디에 저장되나요?</b></summary>

이 Mac의 `~/Library/Application Support/DachsHouse`에만 저장합니다.
</details>

## 후원

<p align="center">
  <img src="Resources/Dachs-peek.png" width="190" alt="빼꼼 인사하는 닥스">
</p>

<p align="center">
  DachsHouse가 도움이 되었다면 닥스에게 간식을 주세요.<br><br>
  <a href="https://github.com/sponsors/splatoon-git"><img src="https://img.shields.io/badge/GitHub%20Sponsors-%ED%9B%84%EC%9B%90%ED%95%98%EA%B8%B0-65432b?style=for-the-badge&logo=githubsponsors&logoColor=white" alt="GitHub Sponsors에서 후원하기"></a>
</p>

## 문의

버그를 찾았거나 필요한 기능이 있으면 [이슈](https://github.com/bananapanya/dachshouse/issues)에 남겨 주세요. 그 밖의 문의는 [contact@bananapanya.com](mailto:contact@bananapanya.com)으로 보내 주세요.

코드를 고치려면 [CLAUDE.md](CLAUDE.md)의 개발 안내를 먼저 읽어 주세요.

## 라이선스

[MIT](LICENSE) © 2026 BananaPanya
