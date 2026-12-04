import AppKit
import SwiftUI

@main
struct HouseApp: App {
    @StateObject var model = HouseModel()
    var body: some Scene {
        Window("DachsHouse", id: "house") {
            Content(model: model).frame(minWidth: 940, minHeight: 590)
                .onAppear { model.start() }
                .environment(\.locale, Locale(identifier: "ko_KR"))
        }.defaultSize(width: 1100, height: 700)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("저장 공간") { model.switchPage(.overview) }.keyboardShortcut("1")
                Button("설치 앱") { model.switchPage(.apps) }.keyboardShortcut("2")
                Button("AI 저장 공간") { model.switchPage(.agents) }.keyboardShortcut("3")
                Button("잔여 파일") { model.switchPage(.remains) }.keyboardShortcut("4")
            }
        }
    }
}
