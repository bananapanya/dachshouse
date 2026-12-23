import AppKit
import SwiftUI

/// "다운로드 › 거래처 › 문서" for a folder inside one of the sorted folders.
func sortLabel(_ folder: URL, roots: [URL]) -> String {
    let path = folder.standardizedFileURL.path
    guard let root = roots.map(\.standardizedFileURL).filter({ path.hasPrefix($0.path + "/") }).max(by: { $0.path.count < $1.path.count }) else {
        return shortPath(folder).replacingOccurrences(of: "/", with: " › ")
    }
    return ([folderName(root)] + path.dropFirst(root.path.count + 1).split(separator: "/").map(String.init)).joined(separator: " › ")
}
/// Korean names for the standard folders, which the app's own localization would leave in English.
func folderName(_ url: URL) -> String {
    let names = ["Downloads": "다운로드", "Documents": "문서", "Desktop": "바탕화면"]
    if url.deletingLastPathComponent().path == userHome.path, let name = names[url.lastPathComponent] { return name }
    return fm.displayName(atPath: url.path)
}

struct TidyView: View {
    @ObservedObject var model: HouseModel
    @HouseState private var expanded = Set<String>()
    @HouseState private var pendingAuto: Int?
    private var tab: TidyTab { model.tidyTab }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                PageTitle(title: Page.tidy.rawValue)
                Spacer()
                if let batch = model.undoBatch {
                    Button { model.undoTidy() } label: { Label("되돌리기", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(ActionStyle()).disabled(model.moving)
                        .help(dayTime(batch.date) + (batch.auto ? " 자동 분류로" : "에") + " 옮긴 \(batch.moves.count)개 복원")
                }
                if let date = model.tidyScanned[tab] {
                    Text("검사 " + dayTime(date)).font(.caption).foregroundStyle(.secondary).padding(.top, 8)
                }
                let initial = model.tidyScanned[tab] == nil
                RefreshButton(title: initial ? "검사 시작" : "다시 검사", busy: model.tidyBusy.contains(tab),
                              disabled: model.moving, primary: initial) { model.scanTidy(tab) }
            }
            Picker("정리 방식", selection: $model.tidyTab) {
                ForEach(TidyTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).fixedSize()
            FolderChips(model: model, sort: tab == .sort)
            options
            TidyResults(model: model, expanded: $expanded).padding(14).panelStyle()
        }
        .padding(24)
        .onChange(of: model.tidyTab) { _, _ in expanded.removeAll() }
        .alert("자동 분류를 켤까요?", isPresented: Binding(get: { pendingAuto != nil }, set: { if !$0 { pendingAuto = nil } })) {
            Button("취소", role: .cancel) { pendingAuto = nil }
            Button("켜기") {
                if let hours = pendingAuto {
                    model.tidySettings.autoSort = hours
                    model.tidySettings.lastAuto = nil
                    model.autoSortIfDue()
                }
                pendingAuto = nil
            }
        } message: {
            Text("지금 한 번, 이후 앱 실행 중 \(TidySettings.autoLabel(pendingAuto ?? 0)) 확인 없이 파일을 옮깁니다.\n\n열려 있는 파일, 1시간 이내에 변경되거나 폴더에 들어온 파일은 제외합니다. 휴지통은 사용하지 않습니다. ‘되돌리기’로 최근 이동을 취소할 수 있습니다.")
        }
    }
    @ViewBuilder private var options: some View {
        switch tab {
        case .large:
            HStack(spacing: 16) {
                Picker("크기", selection: $model.tidySettings.largeMinimum) {
                    ForEach([100_000_000, 500_000_000, 1_000_000_000, 5_000_000_000] as [Int64], id: \.self) { Text(diskText($0) + " 이상").tag($0) }
                }.fixedSize()
                Picker("정렬", selection: $model.tidySettings.largeOrder) {
                    ForEach(LargeOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.fixedSize()
                Spacer()
            }.font(.callout)
        case .duplicates:
            HStack(spacing: 16) {
                Picker("크기", selection: $model.tidySettings.minimum) {
                    Text("모든 크기").tag(Int64(1)); Text("100 KB 이상").tag(Int64(100_000)); Text("1 MB 이상").tag(Int64(1_000_000))
                    Text("10 MB 이상").tag(Int64(10_000_000)); Text("100 MB 이상").tag(Int64(100_000_000))
                }.fixedSize()
                Picker("남길 파일", selection: $model.tidySettings.keep) {
                    ForEach(KeepPolicy.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.fixedSize()
                Spacer()
            }.font(.callout)
        case .sort:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 14) {
                    Button { model.editingRules = true } label: {
                        Label("분류 규칙 \(model.tidySettings.rules.filter(\.on).count)개 편집", systemImage: "slider.horizontal.3")
                    }.buttonStyle(ActionStyle())
                    Toggle("규칙에 없는 파일은 '기타' 폴더로", isOn: $model.tidySettings.others).toggleStyle(.checkbox)
                    Spacer()
                    Picker("자동 실행", selection: Binding(get: { model.tidySettings.autoSort }, set: { hours in
                        if hours == 0 { model.tidySettings.autoSort = 0 }
                        else if model.tidySettings.autoSort == 0 { pendingAuto = hours }
                        else { model.tidySettings.autoSort = hours }
                    })) {
                        ForEach(TidySettings.autoChoices, id: \.self) { Text(TidySettings.autoLabel($0)).tag($0) }
                    }.fixedSize()
                }
                if let issue = model.autoSortIssue {
                    Label("자동 분류 멈춤 · " + issue, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Ink.clay)
                } else if model.tidySettings.autoSort > 0 {
                    Label("자동 분류 켜짐 · \(TidySettings.autoLabel(model.tidySettings.autoSort)) · 앱 실행 중에만 적용" + (model.autoStatus.map { " · 마지막 " + $0 } ?? ""),
                          systemImage: "clock.arrow.circlepath").font(.caption).foregroundStyle(Ink.accent)
                }
            }.font(.callout)
        case .versions:
            VersionOptions(model: model)
        }
    }
}

struct VersionOptions: View {
    @ObservedObject var model: HouseModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 16) {
                Picker("남길 버전", selection: $model.tidySettings.versionKeep) {
                    ForEach(1...3, id: \.self) { Text("최근 \($0)개").tag($0) }
                }.fixedSize()
                Picker("이전 버전은", selection: $model.tidySettings.versionAction) {
                    ForEach(VersionAction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.fixedSize()
                switch model.tidySettings.versionAction {
                case .backupHere:
                    TextField("백업 폴더 이름", text: $model.tidySettings.backupName).textFieldStyle(.roundedBorder).frame(width: 110)
                        .help("버전이 있던 폴더 안에 이 이름의 폴더를 만들어 옮깁니다")
                    if !model.tidySettings.backupNameValid { Text("쓸 수 없는 이름").font(.caption).foregroundStyle(Ink.clay) }
                case .backupCentral:
                    Button {
                        if let url = model.chooseTidyFolder(prompt: "백업 폴더로 쓰기", from: model.activeTidyRoots) { model.tidySettings.central = url.path }
                    } label: {
                        Label(model.tidySettings.central.map { shortPath(URL(fileURLWithPath: $0)) } ?? "백업 폴더 고르기", systemImage: "folder")
                            .lineLimit(1).truncationMode(.middle)
                    }.buttonStyle(ActionStyle()).frame(maxWidth: 220)
                case .trash: EmptyView()
                }
                Spacer()
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("버전 표시 단어").foregroundStyle(.secondary)
                WordsField(text: Binding(get: { model.tidySettings.versionWords.joined(separator: ", ") },
                                         set: { model.tidySettings.versionWords = RuleCondition(.name, .contains, $0).rawWords }),
                           hint: "final, 최종, 수정")
            }
            Text("(1), copy, 복사본, v2는 자동 인식합니다.").font(.caption).foregroundStyle(.secondary)
        }.font(.callout)
    }
}

struct FolderChips: View {
    @ObservedObject var model: HouseModel
    let sort: Bool
    var body: some View {
        let scope = model.tidyScope
        // A folder to sort may be out of reach for now, such as one on an external disk.
        let all = scope + (sort ? model.sortRoots.filter { r in !scope.contains { $0.path == r.path } } : [])
        HStack(spacing: 8) {
            Text(sort ? "분류할 폴더" : "검사할 폴더").font(.caption.bold()).foregroundStyle(.secondary).fixedSize()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(all, id: \.path) { url in
                        let on = sort ? model.tidySettings.sortTargets.contains(url.path) : !model.tidySettings.off.contains(url.path)
                        Button { if sort { model.toggleSortRoot(url) } else { model.toggleTidyRoot(url) } } label: {
                            HStack(spacing: 5) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle").imageScale(.small)
                                Text(folderName(url))
                            }.font(.system(size: 11, weight: .semibold)).fixedSize()
                                .padding(.horizontal, 9).padding(.vertical, 6)
                                .foregroundStyle(on ? Ink.accent : .secondary)
                                .background(on ? Ink.active : .clear, in: Capsule())
                                .overlay(Capsule().strokeBorder(.primary.opacity(on ? 0 : 0.14)))
                        }.buttonStyle(.plain).help(shortPath(url)).disabled(model.moving)
                            .accessibilityLabel(folderName(url)).accessibilityValue(on ? "켜짐" : "꺼짐")
                            .contextMenu {
                                Button("Finder에서 열기") { NSWorkspace.shared.open(url) }
                                if model.tidySettings.extra.contains(url.path) { Button("목록에서 빼기") { model.removeTidyFolder(url) } }
                            }
                    }
                }
            }
            AddFolderButton(title: "폴더 추가", disabled: model.moving) { model.addTidyFolder(sort: sort) }.fixedSize()
        }
    }
}

struct TidyResults: View {
    @ObservedObject var model: HouseModel
    @Binding var expanded: Set<String>
    var body: some View {
        let tab = model.tidyTab
        let groups = model.tidyGroups[tab]
        let candidates = (groups ?? []).flatMap(\.removable)
        let usable = candidates.filter { model.tidyLock($0) == nil }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(summary(groups)).font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                if let groups, !groups.isEmpty {
                    if tab != .large {
                        let allOpen = groups.allSatisfy { expanded.contains($0.id) }
                        Button(allOpen ? "모두 접기" : "모두 펼치기") { expanded = allOpen ? [] : Set(groups.map(\.id)) }.font(.caption)
                    }
                    Button("모두 선택/해제") { model.toggleTidy(usable) }.font(.caption).disabled(usable.isEmpty || model.moving || model.tidyBusy.contains(tab))
                }
            }
            Divider()
            if model.tidyBusy.contains(tab) {
                SniffingProgress(text: tab == .duplicates ? "중복 파일 검사 중…" : "파일 검사 중…")
            } else if let groups {
                if groups.isEmpty {
                    EmptyBlock(icon: "tray", title: "정리할 항목 없음", message: emptyMessage(tab), pose: .stretch).frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            if tab == .large {
                                ForEach(large(groups)) { group in
                                    TidyFileRow(model: model, group: group, file: group.files[0])
                                    Divider()
                                }
                            } else { ForEach(groups) { group in
                                let open = expanded.contains(group.id)
                                TidyGroupHeader(model: model, group: group, open: open) {
                                    if open { expanded.remove(group.id) } else { expanded.insert(group.id) }
                                }
                                if open {
                                    ForEach(group.files) { file in TidyFileRow(model: model, group: group, file: file).padding(.leading, 46) }
                                }
                                Divider()
                            } }
                        }
                    }
                }
            } else {
                EmptyBlock(icon: "folder", title: startTitle(tab), message: startMessage(tab), pose: .listen)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                let chosen = candidates.filter { model.tidyChecked.contains($0.id) }
                Text("\(chosen.count)개 선택 · " + diskText(chosen.reduce(0) { $0 + $1.size })).font(.caption.monospacedDigit())
                Spacer()
                if model.moving { ProgressView().controlSize(.small) }
                Button { model.reviewTidy() } label: { Label(actionTitle(tab), systemImage: tab == .large || tab == .duplicates || (tab == .versions && model.tidySettings.versionAction == .trash) ? "trash" : "folder") }
                    .buttonStyle(ActionStyle(primary: true)).disabled(chosen.isEmpty || model.moving || model.tidyBusy.contains(tab))
            }
        }
    }
    /// Files never opened come first when looking for what is no longer needed.
    private func large(_ groups: [TidyGroup]) -> [TidyGroup] {
        guard model.tidySettings.largeOrder == .unused else { return groups }
        return groups.sorted { a, b in
            let x = a.files[0].used ?? .distantPast, y = b.files[0].used ?? .distantPast
            return x != y ? x < y : a.files[0].size > b.files[0].size
        }
    }
    private func summary(_ groups: [TidyGroup]?) -> String {
        guard let groups else { return "검사 전" }
        let files = groups.flatMap(\.removable)
        let bytes = diskText(files.reduce(0) { $0 + $1.size })
        switch model.tidyTab {
        case .large: return "파일 \(files.count)개 · \(bytes)"
        case .duplicates: return "같은 파일 \(groups.count)묶음 · 지울 수 있는 사본 \(files.count)개 · \(bytes)"
        case .versions: return "버전이 여러 개인 문서 \(groups.count)개 · 이전 버전 \(files.count)개 · \(bytes)"
        case .sort: return "옮길 폴더 \(groups.count)곳 · 파일 \(files.count)개 · \(bytes)"
        }
    }
    private func emptyMessage(_ tab: TidyTab) -> String {
        switch tab {
        case .large: return diskText(model.tidySettings.largeMinimum) + " 이상인 파일이 없습니다."
        case .duplicates: return "내용이 같은 파일이 없습니다."
        case .versions: return "버전 표시가 있는 문서가 없습니다."
        case .sort: return "폴더 바로 아래에 규칙과 일치하는 파일이 없습니다."
        }
    }
    private func startTitle(_ tab: TidyTab) -> String {
        switch tab {
        case .large: return "공간을 많이 차지하는 파일 찾기"
        case .duplicates: return "내용이 같은 파일 찾기"
        case .versions: return "문서의 이전 버전 찾기"
        case .sort: return "흩어진 파일을 폴더로 나누기"
        }
    }
    private func startMessage(_ tab: TidyTab) -> String {
        switch tab {
        case .large: return "하위 폴더까지 찾습니다. 앱 패키지, 개발 프로젝트, iCloud에만 있는 파일은 제외합니다."
        case .duplicates: return "파일 내용을 비교합니다. iCloud에만 있는 파일은 제외합니다."
        case .versions: return "‘보고서 v2’, ‘보고서_최종’처럼 이름이 비슷한 문서를 찾습니다. 사진·동영상·음악은 제외합니다."
        case .sort: return "폴더 바로 아래의 파일만 검사합니다. 이동할 위치를 먼저 확인할 수 있습니다."
        }
    }
    private func actionTitle(_ tab: TidyTab) -> String {
        switch tab {
        case .large, .duplicates: return "휴지통으로 이동…"
        case .versions: return model.tidySettings.versionAction == .trash ? "휴지통으로 이동…" : "백업 폴더로 이동…"
        case .sort: return "폴더로 이동…"
        }
    }
}

struct TidyGroupHeader: View {
    @ObservedObject var model: HouseModel
    let group: TidyGroup
    let open: Bool
    let toggleOpen: () -> Void
    var body: some View {
        let usable = group.removable.filter { model.tidyLock($0) == nil }
        let count = group.removable.filter { model.tidyChecked.contains($0.id) }.count
        HStack(spacing: 9) {
            Button { model.toggleTidy(usable) } label: {
                Image(systemName: count == 0 ? "square" : count >= usable.count ? "checkmark.square.fill" : "minus.square.fill")
                    .font(.system(size: 15)).foregroundStyle(count == 0 ? Color.secondary : Ink.accent)
            }.buttonStyle(.plain).disabled(usable.isEmpty || model.moving).opacity(usable.isEmpty ? 0.35 : 1)
                .accessibilityLabel(group.title + " 전체 선택")
                .accessibilityValue(count == 0 ? "선택 안 됨" : count >= usable.count ? "선택됨" : "일부 선택됨")
            Button(action: toggleOpen) {
                HStack(spacing: 9) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.tidyTab == .sort ? "→ " + (group.destination.map { sortLabel($0, roots: model.sortRoots) } ?? group.title) : group.title)
                            .font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    Text((model.tidyTab == .duplicates ? "사본 " : model.tidyTab == .versions ? "이전 버전 " : "") + "\(group.removable.count)개").font(.caption).foregroundStyle(.secondary).fixedSize()
                    Text(diskText(group.removable.reduce(0) { $0 + $1.size })).font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .frame(minWidth: 78, alignment: .trailing)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(open ? "접기" : "파일 목록 펼치기")
        }.padding(.vertical, 10)
    }
    private var detail: String {
        switch model.tidyTab {
        case .large: return group.files.first.map { shortPath($0.folder) } ?? ""
        case .duplicates:
            return "같은 내용 \(group.files.count)개 · 남길 파일 " + (group.keepers.first.map { shortPath($0.url) } ?? "없음")
        case .versions:
            return "버전 \(group.files.count)개 · " + shortPath(group.files[0].folder) + " · 남길 버전 \(group.keepers.count)개"
        case .sort:
            return "규칙 '\(group.title)' · " + (group.destination.map(shortPath) ?? "")
        }
    }
}

struct TidyFileRow: View {
    @ObservedObject var model: HouseModel
    let group: TidyGroup
    let file: TidyFile
    private var when: String {
        guard model.tidyTab == .large else { return "수정 " + dayTime(file.modified) }
        guard let used = file.used else { return "연 기록 없음 · 수정 " + longDay(file.modified) }
        return "마지막으로 연 날 " + longDay(used)
    }
    /// Large files are often years old, so the year matters here.
    private func longDay(_ date: Date) -> String {
        date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "ko_KR")))
    }
    var body: some View {
        let kept = group.keep.contains(file.id)
        HStack(spacing: 9) {
            if kept {
                Image(systemName: "star.fill").foregroundStyle(Ink.accent).frame(width: 16).help("남길 파일").accessibilityHidden(true)
            } else {
                Toggle("", isOn: Binding(get: { model.tidyChecked.contains(file.id) }, set: { _ in model.toggleTidy([file]) }))
                    .labelsHidden().toggleStyle(.checkbox).disabled(model.tidyLock(file) != nil || model.moving)
                    .accessibilityLabel(file.name + " 선택")
            }
            AppLogo(url: file.url, size: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if kept { Text("남김").font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.accent) }
                    Text(file.name).lineLimit(1).truncationMode(.middle).font(.system(size: 12, weight: .medium))
                }
                Text(shortPath(file.folder) + "  ·  " + when).font(.system(size: 10))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(file.id)
            }
            Spacer(minLength: 4)
            if let reason = model.tidyLock(file) { Label(reason, systemImage: "lock.fill").font(.caption2).foregroundStyle(.secondary) }
            Text(diskText(file.size)).font(.caption.monospacedDigit()).lineLimit(1)
            if model.tidyTab == .duplicates || model.tidyTab == .versions {
                let action = kept ? "남기지 않기" : model.tidyTab == .duplicates ? "이 파일을 남기기" : "이 버전도 남기기"
                Button { model.setKept(file, in: group.id) } label: { Image(systemName: kept ? "star.slash" : "star") }
                    .buttonStyle(.plain).disabled(model.moving || (kept && (model.tidyTab == .duplicates || group.keep.count == 1)))
                    .help(action).accessibilityLabel(file.name + " " + action)
            }
            RevealButton(url: file.url)
        }.padding(.vertical, 7).contentShape(Rectangle()).contextMenu {
            Button("열기") { NSWorkspace.shared.open(file.url) }
            Button("Finder에서 보기") { reveal(file.url) }
        }
    }
}

/// The one way into moving files from the tidy page.
struct TidySheet: View {
    let review: TidyReview
    @ObservedObject var model: HouseModel
    private var sections: [(title: String, items: [TidyItem])] {
        let grouped = Dictionary(grouping: review.items) { item -> String in
            if case .move(let folder) = item.action { return shortPath(folder) } else { return "휴지통" }
        }
        return grouped.map { ($0.key, $0.value) }.sorted { $0.title < $1.title }
    }
    var body: some View {
        let trashing = review.items.contains { $0.action == .trash }
        let moving = review.items.contains { $0.action != .trash }
        VStack(alignment: .leading, spacing: 12) {
            PageTitle(title: trashing && !moving ? "휴지통으로 이동" : "폴더로 옮기기",
                      subtitle: "선택한 \(review.items.count)개 · " + diskText(review.items.reduce(0) { $0 + $1.file.size }))
            BackupLine(center: model.care)
            List(sections, id: \.title) { section in
                Section((section.title == "휴지통" ? "휴지통으로" : "→ " + section.title) + "  ·  \(section.items.count)개") {
                    ForEach(section.items) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.file.name).font(.headline).lineLimit(1).truncationMode(.middle)
                            Text(shortPath(item.file.folder)).font(.caption).textSelection(.enabled)
                        }.padding(.vertical, 2)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if review.tab == .duplicates { Text("이동 직전에 남길 파일과 내용을 다시 비교합니다.") }
                if trashing { Text("휴지통을 비우기 전까지 Finder에서 복원할 수 있습니다.") }
                if moving { Text("이름이 겹치면 뒤에 숫자를 붙입니다. 최근 이동은 ‘되돌리기’로 취소할 수 있습니다.") }
            }.font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("취소") { model.tidyReview = nil }.keyboardShortcut(.cancelAction)
                Button(trashing && !moving ? "휴지통으로 이동" : "옮기기") { model.submitTidy(review) }.buttonStyle(ActionStyle(primary: true))
            }
        }.padding(22).frame(width: 600, height: 460)
    }
}

/// Rules are built from menus: what to look at, how to compare, and a plain word or number.
/// Order is priority: the first rule that places a file wins.
struct SortRulesSheet: View {
    @ObservedObject var model: HouseModel
    @Environment(\.dismiss) private var dismiss
    @HouseState private var rules = [SortRule]()
    @HouseState private var selection: UUID?
    @HouseState private var sample = [FileContext]()
    @HouseState private var loaded = false
    @HouseState private var matched = [(file: TidyFile, folder: URL)]()
    @HouseState private var matchedFor: UUID?
    private struct PreviewKey: Equatable { let rules: [SortRule]; let selection: UUID?; let loaded: Bool }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageTitle(title: "분류 규칙", subtitle: "폴더 바로 아래의 파일에 처음 일치하는 규칙을 적용합니다.")
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    List(selection: $selection) {
                        ForEach(Array(rules.enumerated()), id: \.element.id) { n, rule in
                            HStack(spacing: 6) {
                                Text("\(n + 1)").font(.system(size: 10, weight: .bold).monospacedDigit()).foregroundStyle(.secondary).frame(width: 16, alignment: .trailing)
                                Toggle(rule.name + " 사용", isOn: Binding(get: { rule.on }, set: { on in if let i = rules.firstIndex(where: { $0.id == rule.id }) { rules[i].on = on } }))
                                    .labelsHidden().toggleStyle(.checkbox)
                                Text(rule.name.isEmpty ? "이름 없는 규칙" : rule.name).lineLimit(1).foregroundStyle(rule.on ? .primary : .secondary)
                                Spacer(minLength: 2)
                                if problem(rule) != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Ink.clay).imageScale(.small) }
                            }.tag(rule.id)
                        }.onMove { rules.move(fromOffsets: $0, toOffset: $1) }
                    }.listStyle(.bordered(alternatesRowBackgrounds: false))
                    HStack(spacing: 6) {
                        Menu {
                            ForEach(RuleTemplate.allCases, id: \.self) { t in
                                Button(t.rawValue + "  ·  " + t.help) { add(t) }
                            }
                        } label: { Image(systemName: "plus") }.menuStyle(.borderlessButton).fixedSize().help("규칙 추가").accessibilityLabel("규칙 추가")
                        Button { duplicate() } label: { Image(systemName: "plus.square.on.square") }.help("선택한 규칙 복제").accessibilityLabel("선택한 규칙 복제").disabled(index == nil)
                        Button { rules.removeAll { $0.id == selection }; selection = rules.first?.id } label: { Image(systemName: "minus") }
                            .help("선택한 규칙 지우기").accessibilityLabel("선택한 규칙 지우기").disabled(selection == nil)
                        Button { shift(-1) } label: { Image(systemName: "arrow.up") }.help("우선순위 올리기").accessibilityLabel("우선순위 올리기").disabled(index == 0 || index == nil)
                        Button { shift(1) } label: { Image(systemName: "arrow.down") }.help("우선순위 내리기").accessibilityLabel("우선순위 내리기").disabled(index == nil || index == rules.count - 1)
                    }
                    Text("끌어서 순서를 바꾸세요.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(width: 230)
                Divider().padding(.horizontal, 12)
                if let i = index {
                    // By id: a field that ends editing as its rule is removed would write to an index that is gone.
                    let shown = rules[i], id = shown.id
                    RuleEditor(model: model, rule: Binding(get: { rules.first { $0.id == id } ?? shown }, set: { rule in
                        if let at = rules.firstIndex(where: { $0.id == id }) { rules[at] = rule }
                    }), previews: matchedFor == id ? matched : [], sampled: loaded && matchedFor == id, samples: sample)
                } else {
                    EmptyBlock(icon: "slider.horizontal.3", title: "규칙을 고르세요", message: "왼쪽에서 규칙을 고르거나 + 로 새로 만드세요.").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(maxHeight: .infinity)
            HStack {
                Button("기본 규칙으로 되돌리기") { rules = SortRule.standard; selection = rules.first?.id }
                Spacer()
                if let first = rules.lazy.compactMap(problem).first { Text(first).font(.caption).foregroundStyle(Ink.clay).lineLimit(1) }
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("저장") { model.tidySettings.rules = rules; dismiss() }.buttonStyle(ActionStyle(primary: true))
                    .keyboardShortcut(.defaultAction).disabled(rules.contains { problem($0) != nil })
            }
        }.padding(22).frame(width: 860, height: 600)
        .onAppear {
            rules = model.tidySettings.rules
            selection = rules.first?.id
            let roots = model.sortRoots, locations = model.layout
            Task {
                let files = await Task.detached(priority: .userInitiated) { locations.tidyFiles(roots, recursive: false) }.value
                sample = files.map { FileContext($0) }
                loaded = true
            }
        }
        // Not in `body`: every sampled file is matched against every rule, and typing in a rule would do that per keystroke.
        .task(id: PreviewKey(rules: rules, selection: selection, loaded: loaded)) {
            guard loaded, let id = selection else { return }
            if matchedFor == id { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            matched = previews(id)
            matchedFor = id
        }
    }
    private var index: Int? { rules.firstIndex { $0.id == selection } }
    /// New rules go to the top so they come before the kind rules; a catch-all goes to the bottom.
    private func add(_ template: RuleTemplate) {
        let rule = template.rule
        if template == .date { rules.append(rule) } else { rules.insert(rule, at: 0) }
        selection = rule.id
    }
    private func duplicate() {
        guard let i = index else { return }
        var copy = rules[i]
        copy.id = UUID()
        copy.name += " 사본"
        rules.insert(copy, at: i + 1)
        selection = copy.id
    }
    private func shift(_ by: Int) {
        guard let i = index, rules.indices.contains(i + by) else { return }
        rules.swapAt(i, i + by)
    }
    private func problem(_ rule: SortRule) -> String? {
        guard rule.on else { return nil }
        let name = rule.name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return "규칙 이름을 적으세요" }
        if rule.conditions.isEmpty { return "'\(name)'에 조건이 없습니다" }
        if rule.segments.isEmpty && rule.destination == nil { return "'\(name)'에 폴더 단계를 하나 이상 넣으세요" }
        if rule.segments.contains(where: { $0.kind == .text && $0.text.split(separator: "/").contains { FolderSegment.clean(String($0)) == nil } || ($0.kind == .text && $0.text.isEmpty) }) {
            return "'\(name)'의 폴더 이름을 확인하세요"
        }
        if rule.usesWord && !rule.conditions.contains(where: \.givesWord) {
            return "'\(name)': '조건에 맞은 단어'를 쓰려면 이름·받은 곳·태그 조건에 단어를 적으세요"
        }
        return nil
    }
    /// Files in the sorted folders this rule would take, given the rules above it, and where each would go.
    private func previews(_ id: UUID) -> [(file: TidyFile, folder: URL)] {
        var settings = model.tidySettings
        settings.rules = rules
        settings.others = false
        let spelling = Layout.spellingMemo()
        return sample.compactMap { ctx in
            guard let place = Layout.sortDestination(ctx.file, settings, context: ctx, spelling: spelling), place.id == id else { return nil }
            return (ctx.file, place.folder)
        }
    }
}

struct RuleEditor: View {
    @ObservedObject var model: HouseModel
    @Binding var rule: SortRule
    let previews: [(file: TidyFile, folder: URL)]
    let sampled: Bool
    let samples: [FileContext]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("이름").frame(width: 60, alignment: .leading)
                    TextField("규칙 이름", text: $rule.name).textFieldStyle(.roundedBorder)
                }
                HStack(spacing: 6) {
                    Text("다음 조건을")
                    Picker("조건을 만족하는 방식", selection: $rule.matchAll) { Text("모두").tag(true); Text("하나라도").tag(false) }.labelsHidden().fixedSize()
                    Text("만족하는 파일을")
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach($rule.conditions) { $condition in
                        ConditionRow(condition: $condition, samples: samples) { rule.conditions.removeAll { $0.id == condition.id } }
                    }
                    Button { rule.conditions.append(RuleCondition(.name, .contains)) } label: { Label("조건 추가", systemImage: "plus.circle") }
                        .buttonStyle(.plain).foregroundStyle(Ink.accent)
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Ink.card, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.09)))
                HStack(spacing: 8) {
                    Picker("옮길 곳", selection: Binding(get: { rule.destination == nil }, set: { inside in
                        if inside { rule.destination = nil }
                        else { chooseDestination() }
                    })) {
                        Text("분류할 폴더 안").tag(true)
                        Text("다른 폴더 안").tag(false)
                    }.fixedSize()
                    if let chosen = rule.destination {
                        Text(shortPath(URL(fileURLWithPath: chosen))).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                        Button("바꾸기", action: chooseDestination)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array($rule.segments.enumerated()), id: \.element.id) { n, $segment in
                        SegmentRow(segment: $segment, level: n + 1) { rule.segments.removeAll { $0.id == segment.id } }
                    }
                    Menu {
                        ForEach(SegmentKind.allCases, id: \.self) { kind in
                            Button(kind.rawValue) { rule.segments.append(FolderSegment(kind, text: kind == .text ? "새 폴더" : "")) }
                        }
                    } label: { Label("폴더 단계 추가", systemImage: "plus.circle") }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(Ink.accent)
                    if !rule.segments.isEmpty || rule.destination != nil {
                        Text("모양: " + shape).font(.caption.bold()).foregroundStyle(Ink.accent).lineLimit(1).truncationMode(.head)
                    }
                    Text("없는 폴더는 새로 만듭니다. 폴더 이름을 만들 수 없으면 다음 규칙을 적용합니다.").font(.caption).foregroundStyle(.secondary)
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Ink.card, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.09)))
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(sampled ? "지금 분류할 폴더에서 이 규칙으로 옮길 파일 \(previews.count)개" : "분류할 폴더를 살펴보는 중…")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(previews.prefix(8), id: \.file.id) { p in
                        HStack(spacing: 6) {
                            Text(p.file.name).lineLimit(1).truncationMode(.middle)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary).imageScale(.small)
                            Text(sortLabel(p.folder, roots: model.sortRoots)).lineLimit(1).truncationMode(.head).foregroundStyle(Ink.accent)
                            if Stamp(p.folder.path) == nil { Text("새 폴더").font(.system(size: 9, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 1).background(Ink.active, in: Capsule()) }
                        }.font(.caption)
                    }
                    if previews.count > 8 { Text("외 \(previews.count - 8)개").font(.caption).foregroundStyle(.secondary) }
                }
            }.padding(.trailing, 6).padding(.vertical, 2)
        }
    }
}

extension RuleEditor {
    private func chooseDestination() {
        if let url = model.chooseTidyFolder(prompt: "이 폴더로 옮기기", from: model.sortRoots) { rule.destination = url.path }
    }
    /// What the folders look like, with sample values: "다운로드 › 거래처 › 문서 › 2026년 12월".
    var shape: String {
        let word = rule.conditions.first(where: \.givesWord)?.rawWords.first ?? "등록한 단어"
        let base = rule.destination.map { folderName(URL(fileURLWithPath: $0)) } ?? (model.sortRoots.first.map(folderName) ?? "분류할 폴더")
        let parts = rule.segments.map { s -> String in
            switch s.kind {
            case .text: return s.text.isEmpty ? "폴더" : s.text.replacingOccurrences(of: "/", with: " › ")
            case .word: return word
            case .namePart: return "이름의 " + (s.position == 0 ? "마지막" : ["첫째", "둘째", "셋째"][min(max(s.position, 1), 3) - 1]) + " 부분"
            case .kind: return "문서"
            case .ext: return "PDF"
            case .date: return s.dateStyle.rawValue
            case .site: return "mail.naver.com"
            case .rule: return rule.name
            }
        }
        return ([base] + parts).joined(separator: " › ")
    }
}

struct ConditionRow: View {
    @Binding var condition: RuleCondition
    let samples: [FileContext]
    let remove: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Picker("확인할 항목", selection: Binding(get: { condition.field }, set: { field in
                guard field != condition.field else { return }
                condition.field = field
                condition.op = field.ops[0]
                condition.text = field == .kind ? FileKind.image.rawValue : ""
                condition.number = field == .size ? 100 : field.unit == "일" ? 30 : 0
            })) { ForEach(RuleField.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(width: 110)
                .help(condition.field.help)
            if condition.field == .any {
                Text("다른 규칙에 걸리지 않은 파일 모두").foregroundStyle(.secondary)
            } else {
                if condition.op.needsValue {
                    switch condition.field {
                    case .kind:
                        Picker("파일 종류", selection: $condition.text) { ForEach(FileKind.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) } }.labelsHidden().frame(width: 110)
                    case .size, .age, .created, .added:
                        TextField(condition.field.rawValue, value: $condition.number, format: .number).textFieldStyle(.roundedBorder).frame(width: 70)
                        Text(condition.field.unit ?? "").padding(.top, 4)
                    case .nameDate: EmptyView()
                    default:
                        WordsField(text: $condition.text, hint: condition.field.hint, source: source, files: samples.count, suggest: suggest)
                    }
                }
                Picker("비교 방법", selection: $condition.op) { ForEach(condition.field.ops, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize()
            }
            Spacer(minLength: 0)
            Button(action: remove) { Image(systemName: "minus.circle") }.buttonStyle(.plain).help("조건 지우기").accessibilityLabel("조건 지우기").padding(.top, 3)
        }
    }
    private var source: String {
        switch condition.field {
        case .ext: return "확장자"
        case .source: return "받은 사이트"
        case .tag: return "태그"
        default: return "파일 이름"
        }
    }
    /// Read only when the picker opens: sites and tags come from each file's metadata.
    private func suggest() -> [WordCount] {
        switch condition.field {
        case .ext: return WordSuggestions.extensions(samples)
        case .source: return WordSuggestions.sites(samples)
        case .tag: return WordSuggestions.tags(samples)
        default: return WordSuggestions.names(samples.map(\.file.name))
        }
    }
}

/// Lays chips out in rows, wrapping when a row is full. The last view (the typing field) takes what is left of its row.
struct FlowLayout: SwiftUI.Layout {
    var spacing: CGFloat = 4
    var lastMinimum: CGFloat = 90
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = arrange(proposal.width ?? 400, subviews)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, f) in zip(subviews, arrange(bounds.width, subviews)) {
            v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        var frames = [CGRect](), x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for (n, v) in subviews.enumerated() {
            let last = n == subviews.count - 1 && lastMinimum > 0
            var size = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            size.width = min(size.width, width)
            if last { size.width = max(width - x, lastMinimum) }
            if x > 0 && x + size.width > width {
                y += row + spacing; x = 0; row = 0
                if last { size.width = width }
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            row = max(row, size.height)
        }
        return frames
    }
}

struct WordChip: View {
    let word: String
    var count: Int? = nil
    var chosen = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(word).lineLimit(1).truncationMode(.middle)
                if let count { Text("\(count)").foregroundStyle(.secondary).monospacedDigit() }
                if count == nil { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary) }
                else if chosen { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Ink.accent) }
            }
            .font(.system(size: 11)).padding(.horizontal, 7).padding(.vertical, 2)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .background(chosen ? Ink.active : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(chosen ? Ink.accent.opacity(0.35) : Color.primary.opacity(0.15)).allowsHitTesting(false))
    }
}

/// A list of words as chips. Return or a comma turns what was typed into a chip; words can also be picked
/// from the files being sorted or pasted as a whole list.
struct WordsField: View {
    @Binding var text: String
    let hint: String
    var source = ""
    var files = 0
    /// Words to pick from, if there are files to take them from.
    var suggest: (() -> [WordCount])?
    @HouseState private var draft = ""
    /// The list before the word being typed. What is typed is already in `text`, so saving never loses it.
    @HouseState private var base: String?
    @HouseState private var picking = false
    @HouseState private var pasting = false
    @FocusState private var focused: Bool
    var body: some View {
        let words = RuleCondition(.name, .contains, base ?? text).rawWords
        HStack(alignment: .top, spacing: 4) {
            FlowLayout {
                ForEach(Array(words.enumerated()), id: \.offset) { _, w in
                    WordChip(word: w) { set(RuleCondition.removing(w, from: base ?? text)) }.help("빼기")
                }
                TextField(words.isEmpty ? "예: " + hint : "", text: $draft).textFieldStyle(.plain).font(.system(size: 12)).focused($focused)
                    .onSubmit(commit)
                    .onChange(of: draft) { _, typed in type(typed) }
                    .onChange(of: focused) { _, now in if !now { commit() } }
                    .onKeyPress(.delete) {
                        guard draft.isEmpty, let last = words.last else { return .ignored }
                        set(RuleCondition.removing(last, from: text))
                        return .handled
                    }
            }
            .padding(.horizontal, 5).padding(.vertical, 3).frame(minWidth: 170, maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(focused ? Ink.accent.opacity(0.6) : Color.primary.opacity(0.15)))
            .contentShape(Rectangle()).onTapGesture { focused = true }
            if let suggest {
                Button { picking = true } label: { Image(systemName: "list.bullet.rectangle") }.buttonStyle(.borderless).padding(.top, 3)
                    .help(source + "에서 고르기").accessibilityLabel(source + "에서 고르기")
                    .popover(isPresented: $picking, arrowEdge: .bottom) {
                        SuggestionPicker(source: source, files: files, chosen: Set(RuleCondition(.name, .contains, text).words), suggest: suggest,
                                         toggle: { w, on in set(on ? RuleCondition.adding(w, to: base ?? text) : RuleCondition.removing(w, from: base ?? text)) },
                                         addAll: { list in set(RuleCondition.adding(list.joined(separator: ","), to: base ?? text)) })
                    }
            }
            Button { pasting = true } label: { Image(systemName: "doc.on.clipboard") }.buttonStyle(.borderless).padding(.top, 3)
                .help("여러 단어 한꺼번에 넣기").accessibilityLabel("여러 단어 한꺼번에 넣기")
                .popover(isPresented: $pasting, arrowEdge: .bottom) {
                    PasteWords { set(RuleCondition.adding($0, to: base ?? text)); pasting = false }
                }
        }
    }
    /// Replaces the committed list, keeping the word being typed on the end.
    private func set(_ list: String) {
        if base != nil { base = list; text = RuleCondition.adding(draft, to: list) } else { text = list }
    }
    private func type(_ typed: String) {
        if typed.isEmpty { if let b = base { text = b; base = nil }; return }
        if base == nil { base = text }
        text = RuleCondition.adding(typed, to: base ?? "")
        if typed.rangeOfCharacter(from: CharacterSet(charactersIn: ",;\t\n\r")) != nil { base = nil; draft = "" }
    }
    private func commit() {
        base = nil
        draft = ""
    }
}

/// Words that recur in the sorted folders, with how many files have each. Tapping adds or removes.
struct SuggestionPicker: View {
    let source: String
    let files: Int
    let chosen: Set<String>
    let suggest: () -> [WordCount]
    let toggle: (String, Bool) -> Void
    let addAll: ([String]) -> Void
    @HouseState private var items: [WordCount]?
    @HouseState private var filter = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(source + "에 자주 나온 단어").font(.headline)
            Text("파일 \(files)개에서 찾은 단어 · 숫자는 그 단어가 들어 있는 파일 수")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("찾기", text: $filter).textFieldStyle(.roundedBorder)
            if let items {
                let matching = items.filter { filter.isEmpty || $0.word.localizedCaseInsensitiveContains(filter) }
                let shown = Array(matching.prefix(40))
                if shown.isEmpty {
                    Text(items.isEmpty ? "이 폴더에서 찾은 단어 없음" : "‘\(filter)’ 검색 결과 없음")
                        .font(.caption).foregroundStyle(.secondary).padding(.vertical, 8)
                } else {
                    // A popover sizes to its content, so a scroll view would collapse; the list is capped instead.
                    FlowLayout(lastMinimum: 0) {
                        ForEach(shown) { w in
                            let on = chosen.contains(w.word.lowercased())
                            WordChip(word: w.word, count: w.count, chosen: on) { toggle(w.word, !on) }
                        }
                    }.padding(.vertical, 2)
                    if matching.count > shown.count {
                        Text("자주 나온 순으로 \(shown.count)개 표시 · 나머지 \(matching.count - shown.count)개는 검색으로 찾기").font(.caption).foregroundStyle(.secondary)
                    }
                }
                let common = items.filter { $0.count >= 2 && !chosen.contains($0.word.lowercased()) }.map(\.word)
                HStack {
                    Spacer()
                    Button("2개 이상 파일에 나온 단어 모두 넣기 (\(common.count))") { addAll(common) }.disabled(common.isEmpty)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 8)
            }
        }
        .padding(14).frame(width: 380)
        .onAppear { if items == nil { items = suggest() } }
    }
}

/// A whole list at once, such as a column copied from a spreadsheet.
struct PasteWords: View {
    let add: (String) -> Void
    @HouseState private var pasted = ""
    var body: some View {
        let count = RuleCondition(.name, .contains, RuleCondition.adding(pasted, to: "")).rawWords.count
        VStack(alignment: .leading, spacing: 8) {
            Text("여러 단어 한꺼번에 넣기").font(.headline)
            Text("줄바꿈, 쉼표, 탭으로 구분하세요. 엑셀 열을 붙여 넣을 수 있습니다.").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $pasted).font(.system(size: 12)).frame(height: 140)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15)))
            HStack {
                Text("\(count)개").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("넣기") { add(pasted) }.buttonStyle(ActionStyle(primary: true)).disabled(count == 0)
            }
        }.padding(14).frame(width: 320)
    }
}

struct SegmentRow: View {
    @Binding var segment: FolderSegment
    let level: Int
    let remove: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: level == 1 ? "folder" : "arrow.turn.down.right").foregroundStyle(.secondary).frame(width: 16)
                .padding(.leading, CGFloat(min(level - 1, 3)) * 10)
            Picker("폴더 \(level)단계", selection: $segment.kind) { ForEach(SegmentKind.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().frame(width: 130)
            switch segment.kind {
            case .text:
                TextField("폴더 이름", text: $segment.text).textFieldStyle(.roundedBorder).frame(minWidth: 140)
            case .namePart:
                Picker("나누는 문자", selection: $segment.separator) {
                    ForEach(FolderSegment.separators, id: \.self) { Text($0 == "공백" ? "공백" : "\"" + $0 + "\"").tag($0) }
                }.labelsHidden().fixedSize()
                Text(segment.separator == "공백" ? "으로 나눈" : "로 나눈")
                Picker("쓸 부분", selection: $segment.position) {
                    Text("첫째").tag(1); Text("둘째").tag(2); Text("셋째").tag(3); Text("마지막").tag(0)
                }.labelsHidden().fixedSize()
                Text("부분")
            case .date:
                Picker("날짜 기준", selection: $segment.dateSource) { ForEach(DateSource.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize()
                Picker("날짜 형식", selection: $segment.dateStyle) { ForEach(DateStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.labelsHidden().fixedSize()
            default:
                Text(segment.kind.help).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(action: remove) { Image(systemName: "minus.circle") }.buttonStyle(.plain).help("단계 지우기").accessibilityLabel("단계 지우기")
        }
    }
}
