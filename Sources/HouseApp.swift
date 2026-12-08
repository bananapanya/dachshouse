import AppKit
import SwiftUI

@main
struct HouseApp: App {
    @StateObject var model = HouseModel()
    init() { Updates.shared.start() }
    var body: some Scene {
        Window("DachsHouse", id: "house") {
            Content(model: model).frame(minWidth: 940, minHeight: 590)
                .onAppear { model.start(); DispatchQueue.main.async { Relocation.offer() } }
                .environment(\.locale, Locale(identifier: "ko_KR"))
        }.defaultSize(width: 1100, height: 700)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("DachsHouse에 관하여") { showAbout() }
            }
            UpdateCommands()
            CommandGroup(after: .toolbar) {
                Button("저장 공간") { model.switchPage(.overview) }.keyboardShortcut("1")
                Button("설치 앱") { model.switchPage(.apps) }.keyboardShortcut("2")
                Button("빌드 캐시") { model.switchPage(.dev) }.keyboardShortcut("3")
                Button("AI 저장 공간") { model.switchPage(.agents) }.keyboardShortcut("4")
                Button("잔여 파일") { model.switchPage(.remains) }.keyboardShortcut("5")
                Button("폴더 정리") { model.switchPage(.tidy) }.keyboardShortcut("6")
                Button("휴지통") { model.switchPage(.trash) }.keyboardShortcut("7")
            }
            CommandGroup(replacing: .help) {
                Link("DachsHouse 웹페이지", destination: ProjectLink.website)
                Link("DachsHouse GitHub", destination: ProjectLink.repository)
                Link("문제 신고·제안", destination: ProjectLink.issues)
                Link("이메일 문의", destination: ProjectLink.contact)
                Divider()
                Link("DachsHouse 후원하기", destination: ProjectLink.sponsor)
            }
        }
    }
}

enum ProjectLink {
    static let website = URL(string: "https://bananapanya.com/apps/dachshouse/")!
    static let repository = URL(string: "https://github.com/bananapanya/dachshouse")!
    static let issues = repository.appendingPathComponent("issues")
    static let contact = URL(string: "mailto:contact@bananapanya.com?subject=DachsHouse%20%EB%AC%B8%EC%9D%98")!
    static let sponsor = URL(string: "https://github.com/sponsors/splatoon-git")!
}

@MainActor func showAbout() {
    let center = NSMutableParagraphStyle()
    center.alignment = .center
    center.paragraphSpacing = 6
    let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                               .foregroundColor: NSColor.labelColor, .paragraphStyle: center]
    let credits = NSMutableAttributedString(string: "맥에 쌓인 파일을 찾아 골라서 치우는 디스크 정리 앱\n", attributes: base)
    let links = [("웹페이지", ProjectLink.website), ("GitHub", ProjectLink.repository),
                 ("문의", ProjectLink.contact), ("후원하기", ProjectLink.sponsor)]
    for (index, (title, url)) in links.enumerated() {
        if index > 0 { credits.append(NSAttributedString(string: "  ·  ", attributes: base)) }
        credits.append(NSAttributedString(string: title, attributes: base.merging([.link: url]) { $1 }))
    }
    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
}
