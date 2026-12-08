import AppKit
import SwiftUI

@main
struct HouseApp: App {
    @StateObject var model = HouseModel()
    init() { Updates.start() }
    var body: some Scene {
        Window("DachsHouse", id: "house") {
            Content(model: model).frame(minWidth: 940, minHeight: 590)
                .onAppear { model.start() }
                .environment(\.locale, Locale(identifier: "ko_KR"))
        }.defaultSize(width: 1100, height: 700)
        .commands {
            UpdateCommands()
            CommandGroup(after: .toolbar) {
                Button("저장 공간") { model.switchPage(.overview) }.keyboardShortcut("1")
                Button("설치 앱") { model.switchPage(.apps) }.keyboardShortcut("2")
                Button("빌드 캐시") { model.switchPage(.dev) }.keyboardShortcut("3")
                Button("AI 저장 공간") { model.switchPage(.agents) }.keyboardShortcut("4")
                Button("잔여 파일") { model.switchPage(.remains) }.keyboardShortcut("5")
                Button("휴지통") { model.switchPage(.trash) }.keyboardShortcut("6")
            }
            CommandGroup(replacing: .help) {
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
    static let repository = URL(string: "https://github.com/bananapanya/dachshouse")!
    static let issues = repository.appendingPathComponent("issues")
    static let contact = URL(string: "mailto:contact@bananapanya.com?subject=DachsHouse%20%EB%AC%B8%EC%9D%98")!
    static let sponsor = URL(string: "https://github.com/sponsors/splatoon-git")!
}
