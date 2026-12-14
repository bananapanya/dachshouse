# DachsHouse 그림

내장 이미지 생성 도구로 만든 앱 자산입니다. `House.png`는 첫 화면과 사이드바, `HouseIcon.png`는 Dock 아이콘 원본이며 `DachsHouse.icns`에 macOS 크기별로 패키징했습니다.

## 개집과 닥스

A premium editorial brand illustration for a Mac disk utility called DachsHouse. An unmistakable ENGLISH CREAM LONG-HAIRED MINIATURE DACHSHUND outside its very own extra-long walnut wooden doghouse. Dog is horizontally elongated, very short legs, long narrow muzzle, low floppy ears with long silky feathery platinum cream hair, feathery chest and a gently curling feathered cream plume tail. All body fur pale buttery ivory blond, no brown patches. Dog stands broadside in front of its little den, looking left with gentle attentive eyes. Beautiful sculptural handmade painted wood and layered paper relief illustration, softly carved fur locks, walnut and toasted ochre pitched shingle roof, a small arched entrance. Compact balanced landscape-format isolated vignette, complete roof house tail and legs visible, no lettering or symbols, no border, subtle grounded shadows only below subject. Art direction of an understated cozy stationery brand. Genuine transparent alpha background for use on both an ivory card and a dark walnut app background. No UI, no typography, no collar accessories, not a corgi or spaniel.

## Dock 아이콘

크림색 둥근 사각형은 원화의 일부입니다. macOS가 바깥에 회색 타일을 덧붙이지 않도록 1024×1024 투명 캔버스 가운데에 824×824 크기로 배치합니다. ICNS에 넣을 때는 이 캔버스 전체를 크기별로 축소합니다.

Using the reference mascot and its walnut house, design a finished 1:1 square macOS icon for DachsHouse, transparent outside a rounded-square warm ivory tile with generous macOS icon margins. Fill most of the tile with a charming close portrait of the same pale English cream LONG-HAIRED dachshund, slim elongated muzzle, black nose, silky feathered long ears, glossy dark eyes, head gently turning left. Portrait peeks out of one simple walnut wood arched doghouse doorway capped with a bold triangular wooden pitched roof. Use the same warm handmade sculptural painted wood/paper finish, simplify shapes and maximize legibility down to 32px. Tight confident centered crop; the head and roof are large, two dominant shapes, no full-body scene, no text, no numbers, no extra badge or motifs. This is one complete square Dock icon, not a mockup and no other backdrop.

## 닥스 포즈

DachsTerm 마스코트를 참조해 ImageGen으로 만든 투명 PNG입니다(2026-12-08). 원본은 `Artwork/poses/`, 생성 지시문은 `Artwork/poses/prompts.txt`에 있습니다. 앱에는 여백을 자르고 줄인 `Resources/Dachs-*.png`만 들어갑니다.

| 원본 | 모습 | 쓰는 곳 |
| --- | --- | --- |
| `dachs-sniff.png` | 킁킁 탐색 | 빌드 캐시·AI·잔여 파일 검사 중 |
| `dachs-stretch.png` | 기지개 | 정리할 항목이 없을 때, 휴지통이 비었을 때 |
| `dachs-listen.png` | 뒤돌아보기 | 검색·필터 결과가 없을 때, 빌드 캐시 검사 전 |
| `dachs-retrieve.png` | 폴더 배달 | 휴지통 이동 완료 창 |
| `dachs-peek.png` | 빼꼼 인사 | 휴지통 권한 안내 |
| `dachs-snack.png` | 코 위의 간식 | 보관. 정리 용량 기록 달성 같은 보상 화면에 어울림 |

보관 중인 그림을 쓰려면 줄인 파일을 `Resources/Dachs-이름.png`로 넣고 `Theme.swift`의 `Pose`에 이름을 추가합니다.

## 상태 닥스와 위젯

2026년 12월 14일 내장 ImageGen으로 상태별 포즈와 위젯 배경을 추가했습니다. [생성 지시문](../Artwork/widgets/prompts.md)과 [위젯 예시](../docs/images/widgets-light.png)에서 확인할 수 있습니다.

| 그림 | 쓰는 곳 |
| --- | --- |
| Dachs-rest · Dachs-run | 평상시와 전체 CPU 부하 지속 |
| Dachs-sleep · Dachs-dig | 배터리 부족과 여유 공간 부족 |
| Dachs-listen · Dachs-stretch · Dachs-peek | 메모리 압력 상승, 충전 중, 측정 대기 |
| Skin-grove · Skin-coast · Skin-moon · Skin-snow · Skin-bloom | 초록 산책, 바닷가 노을, 달빛 숲, 눈 내린 밤, 벚꽃길 |

위젯의 바닐라·월넛·그래파이트 배경은 SwiftUI로 그립니다. 그림 위의 글자와 수치는 현재 측정한 값으로 표시합니다.
