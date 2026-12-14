import Foundation

// These identifiers are persisted separately from the localized picker labels.
enum MenuPet: String, CaseIterable, Codable {
    case longhairedDachshund, dachshund, corgi, golden, poodle, maltese, bichon, pomeranian, shiba
    case jindo, borderCollie, husky, beagle, frenchie, pug, schnauzer, dalmatian
    case koreanShorthair, russianBlue, ragdoll, british, persian, siamese, scottishFold, munchkin
    case maineCoon, norwegian, bengal, americanShorthair, angora, bombay, calico, tuxedo

    struct Coat {
        enum Ears { case feathered, long, drop, curls, cloud, pointed, bat, folded, cat, tufted, small, fold }
        enum Tail { case feathered, slim, bob, plume, curl, puff, long }
        let name: String
        let ears: Ears
        let tail: Tail
        let base: Int
        let marking: Int
        let bib: Int
        let iris: Int

        init(_ name: String, _ ears: Ears, _ tail: Tail, _ base: Int, _ marking: Int,
             _ bib: Int = 0xfff6df, iris: Int = 0x9e5738) {
            self.name = name
            self.ears = ears
            self.tail = tail
            self.base = base
            self.marking = marking
            self.bib = bib
            self.iris = iris
        }
    }

    var name: String { coat.name }
    var isDachshund: Bool { self == .dachshund || self == .longhairedDachshund }
    var isCat: Bool {
        switch coat.ears {
        case .cat, .tufted, .small, .fold: return true
        default: return false
        }
    }

    var coat: Coat {
        switch self {
        case .longhairedDachshund: return Coat("장모 닥스", .feathered, .feathered, 0xffdfa0, 0xe69d50, 0xfff4d6)
        case .dachshund: return Coat("단모 닥스", .long, .slim, 0x624037, 0x392732, 0xf2a854)
        case .corgi: return Coat("웰시코기", .bat, .bob, 0xffa639, 0xd66829)
        case .golden: return Coat("골든 리트리버", .drop, .plume, 0xffcc63, 0xe88a2e, 0xffedbc)
        case .poodle: return Coat("푸들", .curls, .puff, 0xe69558, 0xa65332, 0xffd295)
        case .maltese: return Coat("말티즈", .long, .plume, 0xfffcf5, 0xeadbcb, 0xffffff)
        case .bichon: return Coat("비숑 프리제", .cloud, .puff, 0xfffefa, 0xd2ced4, 0xfff7eb)
        case .pomeranian: return Coat("포메라니안", .pointed, .plume, 0xffb349, 0xd96723, 0xffebba)
        case .shiba: return Coat("시바견", .pointed, .curl, 0xe97832, 0xa93f23)
        case .jindo: return Coat("진돗개", .pointed, .curl, 0xfff2d2, 0xe3b07e, 0xffffff)
        case .borderCollie: return Coat("보더콜리", .folded, .plume, 0x454351, 0x292838, 0xfffdf6)
        case .husky: return Coat("허스키", .pointed, .plume, 0x6c7d95, 0x354054, 0xf8fbff, iris: 0x5acafa)
        case .beagle: return Coat("비글", .long, .slim, 0xca6d35, 0x63372d)
        case .frenchie: return Coat("프렌치 불도그", .bat, .bob, 0x635962, 0x3c3641, 0xfff0d2)
        case .pug: return Coat("퍼그", .folded, .curl, 0xeec48e, 0x503536, 0x9b6c56)
        case .schnauzer: return Coat("슈나우저", .folded, .slim, 0x86868e, 0x414350, 0xf4f0e8)
        case .dalmatian: return Coat("달마시안", .drop, .slim, 0xfffdfa, 0x353240, 0xfff3e8)
        case .koreanShorthair: return Coat("코리안 쇼트헤어", .cat, .long, 0xffb349, 0xcd5c22, iris: 0x8abc69)
        case .russianBlue: return Coat("러시안 블루", .cat, .long, 0x869cba, 0x506987, 0xc5d6e6, iris: 0x77e6a9)
        case .ragdoll: return Coat("랙돌", .tufted, .plume, 0xfbf2e6, 0x806458, 0xfffdf7, iris: 0x54b8ff)
        case .british: return Coat("브리티시 쇼트헤어", .small, .long, 0x9296a5, 0x66687a, 0xc4c5ce, iris: 0xffb73d)
        case .persian: return Coat("페르시안", .small, .plume, 0xfffcf7, 0xc6bec2, 0xfff0e1, iris: 0xf9a232)
        case .siamese: return Coat("샴", .cat, .long, 0xf3dcb7, 0x594141, 0xb58a74, iris: 0x66cfff)
        case .scottishFold: return Coat("스코티시 폴드", .fold, .long, 0xe9bc83, 0xb1724f, iris: 0xffba40)
        case .munchkin: return Coat("먼치킨", .small, .long, 0xfffaf1, 0xe38946, iris: 0x93ca65)
        case .maineCoon: return Coat("메인쿤", .tufted, .plume, 0xa27258, 0x50393a, 0xffe2bc, iris: 0xadd55f)
        case .norwegian: return Coat("노르웨이 숲", .tufted, .plume, 0x777889, 0x464554, 0xfff8ed, iris: 0x74cdaa)
        case .bengal: return Coat("벵갈", .cat, .long, 0xd99246, 0x69372b, 0xffdf9d, iris: 0xaade64)
        case .americanShorthair: return Coat("아메리칸 쇼트헤어", .cat, .long, 0xc7cbd2, 0x50505e, 0xf4f3f7, iris: 0x83d57e)
        case .angora: return Coat("터키시 앙고라", .tufted, .plume, 0xffffff, 0xe5dce0, 0xfff9f6, iris: 0x70cdff)
        case .bombay: return Coat("봄베이", .cat, .long, 0x3f3b50, 0x262538, 0x696079, iris: 0xffca34)
        case .calico: return Coat("삼색이", .cat, .long, 0xfff9ee, 0x444154, iris: 0xb5d66b)
        case .tuxedo: return Coat("턱시도", .cat, .long, 0x464353, 0x2e2938, 0xfffdf6, iris: 0xf8cb59)
        }
    }
}
