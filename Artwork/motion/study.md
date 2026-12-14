# 장모 닥스 동작 시안

[기본 자세, 속보와 달리기 시안](dachs-study.png)은 내장 ImageGen으로 만들었습니다. [개집](../../Resources/House.png)과 [앱 아이콘](../../Resources/HouseIcon.png)을 참고했습니다.

## 달리기

산책 위젯에서 쉬는 닥스의 옆모습을 기준으로 ImageGen으로 [달리기 원화](trot-layers.png)를 만들었습니다. 위에서부터 아기, 청년, 성견, 노년 순서로 한 줄에 몸통과 머리, 귀, 꼬리, 발을 배치했습니다. [BakeStride.swift](BakeStride.swift)가 한 주기를 24장으로 만들고 [앱](../../Sources/DachsCels.swift)에서는 완성된 그림을 한 장씩 재생합니다.

앞발과 반대편 뒷발이 함께 닿습니다. 발이 땅에 닿은 동안 네 발이 일정한 속도로 뒤로 이동하고, 발을 뗄 때 발목을 접습니다. 귀와 꼬리는 몸이 들린 뒤에 따라옵니다. [성견 컬러](../../Resources/Dachs-trot-adult.png)와 [단색](../../Resources/Dachs-trot-adult-mask.png) 모두 왼쪽 위부터 한 줄에 여섯 장씩 읽습니다. 한 칸은 320 × 180픽셀입니다.

원화나 보폭을 바꾼 뒤에는 저장소 최상위 폴더에서 다음 명령으로 네 성장 단계의 그림을 다시 만들고 검사합니다.

```sh
mkdir -p build
swiftc -parse-as-library Artwork/motion/BakeStride.swift -o build/bake-stride
build/bake-stride Artwork/motion/trot-layers.png Resources
./test.sh
```

## 산책 위젯의 연속 그림

시안의 왼쪽 옆모습을 기준으로 잠에서 깨는 자세 8장과 하품하고 기지개를 켜는 자세 8장을 ImageGen으로 그렸습니다. 성견의 자세와 순서를 유지하면서 나이별로 주둥이 길이와 귀, 털색을 조절했습니다. 각 칸은 320 × 180픽셀이며 배경이 투명합니다. 단색 그림에는 같은 자세의 윤곽에 눈과 귀, 앞발과 꼬리의 경계를 비웠습니다.

[아기](../../Resources/Dachs-cels-puppy.png) · [청년](../../Resources/Dachs-cels-young.png) · [성견](../../Resources/Dachs-cels-adult.png) · [노년](../../Resources/Dachs-cels-senior.png)

왼쪽 위에서 시작해 행마다 네 칸씩 읽습니다. [DachsCels.swift](../../Sources/DachsCels.swift)의 `DachsCel`이 칸을 고르고 `DachsSequence`가 동작별로 각 그림을 언제 보여 줄지 정합니다.

| 행 | 첫째 칸 | 둘째 칸 | 셋째 칸 | 넷째 칸 |
|---|---|---|---|---|
| 1 | 잠듦 | 눈 뜸 | 고개 들기 시작 | 고개 반쯤 들기 |
| 2 | 귀 기울이기 | 눈 깜빡임 | 킁킁 | 귀 쫑긋 |
| 3 | 숨 고르기 | 하품 | 앞발 뻗기 | 엉덩이 들기 |
| 4 | 기지개 | 꼬리 흔들기 | 고개 들기 | 몸 낮추기 |

## 시안 생성 프롬프트

An original 2D animation artist's clean, finished model sheet for this very specific dog, Dachs. The first supplied image is the PRIMARY reference for the character's identity, silhouette, coat and proportions. The second supplied image is only for his expression. Draw only the DOG in a flat and beautifully refined character design suitable for a tiny desktop companion. No house or other props.

Show the SAME adult pale English cream longhaired miniature DACHSHUND in 4 big drawings arranged 2 by 2 evenly spaced, landscape format. All four drawings strict side profile facing LEFT, entire dog visible. Upper left is the signature alert stand from first reference. Upper right is a brisk grounded trot with ONE tiny forepaw lifted. Lower left running with its stubby paws reaching forward and back, ears trailing very gently. Lower right running with legs passing under torso. Wide white gutters. Pure solid white background, no shadow, no text, no letters, no guides, no labels.

EXTREME low-slung elongated dachshund silhouette is the point. Ridiculously LONG level smooth back with buttery feathering skimming the ground, legs so short only tiny rounded chunky feet and stumpy ankles poke out. Front and rear paws very far apart even while running. Proud graceful upright slender neck. Looooong tapering straight bridge to a chocolate black nose, slim pleasant muzzle, noble gentle small brown almond eye looking ahead with one glint, closed smiling mouth. HUGE long floppy silky curtain ears flow DOWN past its jaw in a few soft undulating locks; relatively slender tail with long light silky flag curving upward in a graceful open hook. Feathered chest. Cream blond throughout including light cream ears, like the first reference. No pointed flame shapes. Not a golden retriever, not orange. No collar.

Professional iconic Japanese stationery mascot. Beautiful solid flat shapes, fine warm brown contour with elegant line weight, subtle 2-tone flat vanilla and apricot shapes suggesting silky draped fur. Distinct expressive anatomy, characterful and calm. No 3D, gradients, realism or hairline detail. Readable and recognizable at postage stamp size.
