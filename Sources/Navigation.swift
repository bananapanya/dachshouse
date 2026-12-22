import SwiftUI

enum PageGroup: String, CaseIterable {
    case status = "시스템 상태"
    case tools = "진단 및 관리"
    case files = "앱 및 파일"

    var pages: [Page] {
        switch self {
        case .status: return [.mac, .memory, .overview, .battery, .network]
        case .tools: return [.diagnosis, .activity, .background, .care]
        case .files: return [.apps, .remains, .tidy, .dev, .agents, .trash]
        }
    }
}

extension Page {
    var shortcut: KeyboardShortcut {
        switch self {
        case .mac: return KeyboardShortcut("0")
        case .overview: return KeyboardShortcut("1")
        case .apps: return KeyboardShortcut("2")
        case .dev: return KeyboardShortcut("3")
        case .agents: return KeyboardShortcut("4")
        case .remains: return KeyboardShortcut("5")
        case .tidy: return KeyboardShortcut("6")
        case .trash: return KeyboardShortcut("7")
        case .battery: return KeyboardShortcut("8")
        case .memory: return KeyboardShortcut("9")
        case .diagnosis: return KeyboardShortcut("d", modifiers: [.command, .shift])
        case .activity: return KeyboardShortcut("h", modifiers: [.command, .shift])
        case .network: return KeyboardShortcut("n", modifiers: [.command, .shift])
        case .background: return KeyboardShortcut("b", modifiers: [.command, .shift])
        case .care: return KeyboardShortcut("m", modifiers: [.command, .shift])
        }
    }

    var shortcutLabel: String {
        (shortcut.modifiers.contains(.shift) ? "⇧⌘" : "⌘") + String(shortcut.key.character).uppercased()
    }
}

// The active view supplies the exact action and availability used by its button.
private struct PageAction {
    let title: String
    let perform: (() -> Void)?
}
private enum RefreshKey: FocusedValueKey { typealias Value = PageAction }
private enum FolderKey: FocusedValueKey { typealias Value = PageAction }
private enum SearchKey: FocusedValueKey { typealias Value = () -> Void }
private enum ExportKey: FocusedValueKey { typealias Value = () -> Void }
private extension FocusedValues {
    var refresh: PageAction? {
        get { self[RefreshKey.self] }
        set { self[RefreshKey.self] = newValue }
    }
    var addFolder: PageAction? {
        get { self[FolderKey.self] }
        set { self[FolderKey.self] = newValue }
    }
    var findInList: (() -> Void)? {
        get { self[SearchKey.self] }
        set { self[SearchKey.self] = newValue }
    }
    var exportHistory: (() -> Void)? {
        get { self[ExportKey.self] }
        set { self[ExportKey.self] = newValue }
    }
}

struct RefreshButton: View {
    var title = "새로 고침"
    var busy = false
    var disabled = false
    var primary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "arrow.clockwise")
        }.buttonStyle(ActionStyle(primary: primary)).disabled(busy || disabled)
            .help(title + " (⌘R)")
            .focusedSceneValue(\.refresh, PageAction(title: title, perform: busy || disabled ? nil : action))
    }
}

struct AddFolderButton: View {
    let title: String
    var disabled = false
    /// Known folders to offer first. ⌘O always opens the folder picker.
    var suggested: [(name: String, add: () -> Void)] = []
    /// Paths added earlier, which can be taken out here.
    var added: [String] = []
    var remove: (String) -> Void = { _ in }
    let action: () -> Void
    var body: some View {
        Group {
            if suggested.isEmpty && added.isEmpty {
                Button(action: action) { Label(title, systemImage: "folder.badge.plus") }
            } else {
                Menu {
                    ForEach(suggested, id: \.name) { Button($0.name, action: $0.add) }
                    if !suggested.isEmpty { Divider() }
                    Button(suggested.isEmpty ? "폴더 선택…" : "다른 폴더…", action: action)
                    if !added.isEmpty {
                        Menu("추가한 폴더 빼기") {
                            ForEach(added, id: \.self) { path in Button(shortPath(URL(fileURLWithPath: path))) { remove(path) } }
                        }
                    }
                } label: { Label(title, systemImage: "folder.badge.plus") }
                    .menuStyle(.button).menuIndicator(.hidden).fixedSize()
            }
        }.buttonStyle(ActionStyle()).disabled(disabled)
            .help(title + " (⌘O)")
            .focusedSceneValue(\.addFolder, PageAction(title: title, perform: disabled ? nil : action))
    }
}

struct ListSearch: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        TextField(placeholder, text: $text).textFieldStyle(.roundedBorder)
            .focused($focused)
            .focusedSceneValue(\.findInList, { focused = true })
            .help(placeholder + " (⌘F)")
    }
}

struct ExportHistoryButton: View {
    let disabled: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label("CSV 저장…", systemImage: "square.and.arrow.up") }
            .disabled(disabled).help("선택한 기간의 메모리 사용량, 압축, 스왑, 압력 저장")
            .focusedSceneValue(\.exportHistory, disabled ? nil : action)
    }
}

struct HouseCommands: Commands {
    @ObservedObject var model: HouseModel
    let open: (Page) -> Void
    @FocusedValue(\.refresh) private var refresh
    @FocusedValue(\.addFolder) private var folder
    @FocusedValue(\.findInList) private var find
    @FocusedValue(\.exportHistory) private var export

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("DachsHouse에 관하여") { showAbout() }
        }
        UpdateCommands()
        CommandGroup(replacing: .newItem) {
            Button((folder?.title ?? "용량 비교 폴더 추가") + "…") {
                if let folder { folder.perform?() }
                else if model.pickFolder() { open(.overview) }
            }.keyboardShortcut("o").disabled(model.moving || (folder != nil && folder?.perform == nil))
            Button("메모리 기록을 CSV로 저장…") { export?() }
                .keyboardShortcut("s", modifiers: [.command, .shift]).disabled(export == nil)
            Divider()
            Button("Finder에서 휴지통 열기") { NSWorkspace.shared.open(TrashBin.home) }
        }
        CommandGroup(after: .pasteboard) {
            Button("목록 검색") { find?() }.keyboardShortcut("f").disabled(find == nil)
        }
        CommandGroup(after: .toolbar) {
            Button(refresh?.title ?? "새로 고침") { refresh?.perform?() }
                .keyboardShortcut("r").disabled(refresh?.perform == nil)
            Divider()
            Button(model.compactSidebar ? "사이드바 펼치기" : "사이드바 접기") { model.compactSidebar.toggle() }
                .keyboardShortcut("s", modifiers: [.option, .command])
            Menu("화면 모드") {
                Picker("화면 모드", selection: $model.appearance) {
                    ForEach(AppearanceChoice.allCases, id: \.self) { choice in Text(choice.label).tag(choice) }
                }.pickerStyle(.inline)
            }
            Menu("테마 색") {
                Picker("테마 색", selection: $model.theme) {
                    ForEach(HouseTheme.allCases, id: \.self) { theme in Text(theme.title).tag(theme) }
                }.pickerStyle(.inline)
            }
            Divider()
            Button("위젯 편집…") {
                open(model.page)
                model.editingWidget = true
            }.keyboardShortcut("w", modifiers: [.command, .option, .shift])
                .disabled(model.editingWidget)
        }
        CommandMenu("이동") {
            ForEach(PageGroup.allCases, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(group.pages) { page in
                        Button { open(page) } label: { Label(page.rawValue, systemImage: page.symbol) }
                            .keyboardShortcut(page.shortcut)
                    }
                }
            }
        }
        CommandGroup(replacing: .help) {
            Link("DachsHouse 사용 설명서", destination: ProjectLink.guide)
            Link("웹사이트", destination: ProjectLink.website)
            Link("GitHub", destination: ProjectLink.repository)
            Divider()
            Link("문제 신고 및 기능 제안", destination: ProjectLink.issues)
            Link("후원하기", destination: ProjectLink.sponsor)
            Link("이메일 문의", destination: ProjectLink.contact)
        }
    }
}
