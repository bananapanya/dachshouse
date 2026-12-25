# DachsHouse 그림

내장 이미지 생성 도구로 만든 앱 자산입니다. `House.png`는 첫 화면과 사이드바, `HouseIcon.png`는 Dock 아이콘 원본이며 `DachsHouse.icns`에 macOS 크기별로 패키징했습니다.

## 개집과 닥스

A premium editorial brand illustration for a Mac disk utility called DachsHouse. An unmistakable ENGLISH CREAM LONG-HAIRED MINIATURE DACHSHUND outside its very own extra-long walnut wooden doghouse. Dog is horizontally elongated, very short legs, long narrow muzzle, low floppy ears with long silky feathery platinum cream hair, feathery chest and a gently curling feathered cream plume tail. All body fur pale buttery ivory blond, no brown patches. Dog stands broadside in front of its little den, looking left with gentle attentive eyes. Beautiful sculptural handmade painted wood and layered paper relief illustration, softly carved fur locks, walnut and toasted ochre pitched shingle roof, a small arched entrance. Compact balanced landscape-format isolated vignette, complete roof house tail and legs visible, no lettering or symbols, no border, subtle grounded shadows only below subject. Art direction of an understated cozy stationery brand. Genuine transparent alpha background for use on both an ivory card and a dark walnut app background. No UI, no typography, no collar accessories, not a corgi or spaniel.

## Dock 아이콘

크림색 둥근 사각형은 원화의 일부입니다. macOS가 바깥에 회색 타일을 덧붙이지 않도록 1024×1024 투명 캔버스 가운데에 824×824 크기로 배치합니다. ICNS에 넣을 때는 이 캔버스 전체를 크기별로 축소합니다. 16px와 32px 그림은 넣지 않습니다. macOS 26부터는 여백이 있는 작은 그림에 회색 판을 덧붙이지만, 큰 그림은 판 없이 줄여서 씁니다.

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

바닐라·월넛·그래파이트와 포슬린·터미널·청사진·오로라 스킨은 [WidgetSkin.swift](../Sources/WidgetSkin.swift)에서 그립니다. [위젯 차트](../Sources/WidgetCharts.swift)는 현재 측정값과 이력을 사용합니다. [대시보드 예시](../docs/images/data-light.png)에는 예시 데이터를 넣었습니다.

## 닥스의 성장

기존 성견의 금빛 털, 눈매와 귀 모양을 기준으로 같은 닥스의 아기, 청년, 노년 시기를 내장 ImageGen으로 그렸습니다. [시기별 비교](../docs/images/life-light.png)와 [참고 그림 및 생성 지시문](../Artwork/family/prompts.md)을 확인하세요.

성견은 기존 파일명을 유지하고 나머지는 파일명에 시기를 넣습니다. 예를 들어 귀를 쫑긋한 아기는 Dachs-puppy-listen.png입니다.

## 움직이는 닥스

[닥스의 하루](../docs/images/dachs-motion.gif), 새근새근, 귀 쫑긋, 기지개는 성장 단계마다 [옆모습 16장](../Artwork/motion/study.md)을 사용합니다. [DachsCels.swift](../Sources/DachsCels.swift)의 순서와 간격에 맞춰 [WidgetDachs.swift](../Sources/WidgetDachs.swift)가 완성된 그림을 한 장씩 보여 줍니다. 단색은 각 자세에 맞춘 흰색 그림을 밝은 스킨에서 검게 칠합니다. 같은 성장 단계와 동작, 색상을 고른 위젯은 재생할 그림을 공유합니다.

[달리기](../docs/images/dachs-widgets.gif)도 같은 옆모습을 사용합니다. [제작 도구](../Artwork/motion/BakeStride.swift)가 [성장 단계별 원화](../Artwork/motion/trot-layers.png)로 컬러와 단색 그림을 만듭니다. 완성된 24장을 가로 6칸, 세로 4칸에 담아 앱에 넣습니다. [메뉴 막대](../docs/images/dachs-menu.gif)는 한 장씩 건너뛴 12장을, 헤더와 산책 위젯은 24장을 재생합니다. CPU 사용률에 따라 한 주기가 0.5~1초 걸립니다.

## 강아지와 고양이

장모 닥스와 단모 닥스를 포함한 강아지 17마리와 고양이 16마리의 얼굴, 빼꼼, 낮잠 그림을 만들었습니다. [생성 지시문과 원화](../Artwork/pets/prompts.md)에서 일곱 장의 투명 PNG를 확인할 수 있습니다.

- [PetPortraits.swift](../Sources/PetPortraits.swift)에서 원화마다 다른 여백에 맞춰 그림 영역을 지정합니다. 메뉴 막대와 위젯에는 필요한 크기로 렌더링합니다.
- [PetArt.swift](../Sources/PetArt.swift)와 [PetRun.swift](../Sources/PetRun.swift)는 단색 아이콘과 12프레임 달리기를 그립니다. [장모 닥스](../docs/images/pet-longhair-light.png)의 단색과 컬러 달리기는 모두 기본 닥스와 같은 옆모습을 사용하며 선택한 성장 단계를 따릅니다. 단모 닥스는 별도 그림을 사용합니다.
