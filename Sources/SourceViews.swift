import SwiftUI

struct HouseArt: View {
    private static let art: NSImage? = {
        Bundle.main.url(forResource: "House", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    }()
    var body: some View {
        Group {
            if let art = Self.art { Image(nsImage: art).resizable().interpolation(.high).scaledToFit() }
            else { Color.clear }
        }.accessibilityHidden(true)
    }
}

struct SniffingProgress: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var still
    @HouseState private var step = false
    var body: some View {
        VStack(spacing: 14) {
            PoseArt(pose: .sniff, height: 92).offset(x: step ? -14 : 14)
                .animation(still ? nil : .easeInOut(duration: 1.6).repeatForever(autoreverses: true), value: step)
                .onAppear { if !still { step = true } }
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(text).font(.callout).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SourcePill: View {
    let label: String
    let icon: String
    let active: Bool
    let count: Int
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).imageScale(.small)
            Text(label)
            Text("\(count)").font(.caption2.monospacedDigit()).opacity(0.75)
        }.font(.system(size: 11, weight: .semibold)).fixedSize()
        .padding(.horizontal, 9).padding(.vertical, 6)
        .foregroundStyle(active ? Color.white : Ink.accent)
        .background(active ? Ink.walnut : Ink.active, in: Capsule())
    }
}

struct SourceInfo: View {
    let app: MacApp
    @ObservedObject var model: HouseModel
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: app.source.channel.icon).font(.title3).foregroundStyle(Ink.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.source.channel.rawValue + "  ·  " + (app.protected ? "조회 전용" : app.source.action)).font(.subheadline.bold())
                Text(app.source.evidence).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                if app.source.manual {
                    Text("제작사의 제거 도구에서 서비스와 드라이버를 함께 정리하세요.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 2)
            if app.source.cask != nil && !app.protected {
                Button("Cask 제거 검토") { model.reviewCask(app) }.buttonStyle(ActionStyle(primary: true))
                    .disabled(model.moving || model.running.contains(app.bundleKey))
            } else if app.source.manual && !app.protected {
                Button("앱 위치 보기") { reveal(app.url) }.buttonStyle(ActionStyle())
            }
        }.padding(10).background(Ink.active.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct PlacementInfo: View {
    let app: MacApp
    @ObservedObject var model: HouseModel
    var body: some View {
        let copies = model.copies(of: app)
        let opens = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundle)?.resolvingSymlinksInPath().path
        let admin = adminComponents(of: app)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Label(app.placement.rawValue, systemImage: app.placement.icon).font(.caption.bold()).fixedSize()
                    .foregroundStyle(app.placement.stray || app.placement == .web ? Ink.clay : Ink.accent)
                Text(app.placement.explanation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !copies.isEmpty {
                Text("같은 앱 \(copies.count + 1)개").font(.caption.bold()).foregroundStyle(Ink.clay)
                ForEach([app] + copies) { copy in
                    Button { model.selectApp(copy.id) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: copy.placement.icon).frame(width: 14)
                            Text(copy.placement.rawValue + " v" + copy.version).fixedSize()
                            Text(shortPath(copy.url)).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                            Spacer(minLength: 2)
                            if copy.id == opens { Text("macOS가 여는 앱").bold().fixedSize() }
                        }.font(.system(size: 11)).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(copy.id)
                }
                Text(app.placement.stray ? "이 사본만 지웁니다. 설정과 데이터는 남겨요." : copies.contains { !$0.placement.stray } ? "두 번 설치되어 있어 설정과 데이터는 표시하지 않아요. 한쪽을 먼저 지우세요." : "설정과 데이터를 함께 지우면 사본에서도 초기화됩니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !model.outsideOwners.isEmpty {
                Text("다른 곳에 같은 앱이 있어 설정과 데이터는 표시하지 않아요. 그 사본이 같은 데이터를 씁니다: " + model.outsideOwners.map(shortPath).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
            }
            if !admin.isEmpty {
                Text("관리자 권한으로 설치된 구성 요소 \(admin.count)개는 이 앱에서 지우지 않아요: " + admin.map(\.path).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
            }
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Ink.active.opacity(0.4), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct CaskSheet: View {
    let plan: CaskReview
    @ObservedObject var model: HouseModel
    @HouseState private var clearPermissions = false
    var body: some View {
        if let c = plan.app.source.cask {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle(title: "Homebrew로 제거", subtitle: "설치 영수증에서 확인한 Cask 전체에 적용합니다.")
                Text(c.command).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Ink.active, in: RoundedRectangle(cornerRadius: 8))
                Text("관리되는 앱  ·  " + plan.affectedApps.joined(separator: ", ")).font(.headline)
                BackupLine(center: model.care)
                Text("Homebrew가 등록 정보와 패키지 구성 요소를 제거합니다. Cask 제거를 되돌리려면 다시 설치해야 합니다.").font(.callout)
                if !c.actions.isEmpty { Text("영수증에 등록된 작업  ·  " + c.actions.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                if c.attention {
                    Label("터미널에서 제작사 제거 절차가 실행됩니다. 필요한 경우 터미널에서 관리자 인증을 요청합니다.", systemImage: "terminal")
                        .font(.callout).foregroundStyle(Ink.clay)
                }
                Divider()
                Text("추가로 휴지통에 옮길 관련 파일  ·  \(plan.extras.count)개").font(.subheadline.bold())
                if !plan.extras.isEmpty {
                    ScrollView { VStack(alignment: .leading, spacing: 4) {
                        ForEach(plan.extras) { Text(shortPath($0.url)).font(.caption).textSelection(.enabled) }
                    }.frame(maxWidth: .infinity, alignment: .leading) }
                } else { Text("관련 파일은 앱 상세 화면에서 선택할 수 있습니다.").font(.caption).foregroundStyle(.secondary) }
                if let app = model.resettable(plan.app) { PermissionToggle(app: app, on: $clearPermissions) }
                Spacer(minLength: 0)
                HStack { Spacer(); Button("취소") { model.caskReview = nil }.keyboardShortcut(.cancelAction)
                    Button(c.attention ? "터미널에서 제거" : "Homebrew로 제거") { model.uninstall(plan, clearPermissions: clearPermissions) }
                        .buttonStyle(ActionStyle(primary: true)) }
            }.padding(24).frame(width: 620, height: 500)
        }
    }
}
