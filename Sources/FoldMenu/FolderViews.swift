import AppKit
import SwiftUI

struct FolderView: View {
    @ObservedObject var store: MenuStore
    var settings: () -> Void
    var activate: (MenuItem) -> Void
    var cancel: () -> Void
    var restore: () -> Void
    var refold: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Fold Menu", systemImage: "folder").font(.headline)
                Text("\(store.selected.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button(action: settings) { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.borderless).help("설정").accessibilityLabel("설정")
            }
            if !store.trusted {
                Text("실제 메뉴바 항목을 열려면 손쉬운 사용 권한이 필요합니다.").foregroundStyle(.secondary)
                Button("손쉬운 사용 허용") { store.requestAccessibility() }
            } else if store.selected.isEmpty {
                Text(usesNativeVisibility ? "폴더가 비어 있습니다. 설정에서 폴더에 넣을 앱을 고르세요."
                                          : "폴더가 비어 있습니다. 설정에서 항목 편집을 시작하세요.").foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.selected) { item in
                            Button { activate(item) } label: {
                                Image(nsImage: item.icon)
                                    .resizable()
                                    .renderingMode(item.icon.isTemplate ? .template : .original)
                                    .foregroundStyle(.primary)
                                    .scaledToFit()
                                    .frame(width: 24, height: 24).frame(width: 38, height: 38)
                            }
                            .buttonStyle(.plain).help(store.skippedReasons[item.id].map { "\(item.name) — \($0)" } ?? item.name)
                            .accessibilityLabel(item.name)
                            .disabled(store.arranging || (usesNativeVisibility && !store.collapsed)
                                      || store.skippedReasons[item.id] != nil)
                            .opacity(store.skippedReasons[item.id] != nil ? 0.35 : 1)
                        }
                    }.padding(2)
                }.frame(height: 44)
            }
            if !store.message.isEmpty {
                Text(store.message).font(.caption).foregroundStyle(.orange)
            }
            if !store.collapsed && !store.layoutEditing && !store.arranging && !store.selected.isEmpty {
                Button("다시 접기", action: refold)
            }
            if store.arranging {
                HStack {
                    Text(store.activity).font(.caption)
                    Spacer()
                    Button("대기 취소", action: cancel)
                }
            } else if store.borrowedCount > 0 {
                Button("꺼낸 항목 되돌리기", action: restore)
            }
        }.padding(16).frame(width: 360)
    }
}

struct SettingsView: View {
    @ObservedObject var store: MenuStore
    var beginEditing: () -> Void
    var finishEditing: () -> Void
    var close: () -> Void
    var cancel: () -> Void
    var refold: () -> Void
    var requestMenuBarAccess: () -> Void
    var toggleSelection: (String, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if usesNativeVisibility { nativeChoices } else { legacyEditing }
            if !store.trusted { Button("손쉬운 사용 허용") { store.requestAccessibility() } }
            if usesNativeVisibility {
                Button("메뉴바 설정 파일 허용", action: requestMenuBarAccess)
            }
            if !CGPreflightScreenCaptureAccess() {
                Button("화면 기록 허용 — 실제 상태 아이콘 표시") { store.requestScreenRecording() }
            }
            if store.arranging {
                HStack { Text(store.activity).font(.caption); Button("대기 취소", action: cancel) }
            }
            if !store.message.isEmpty { Text(store.message).foregroundStyle(.orange).font(.caption) }
            if !store.collapsed && !store.layoutEditing && !store.arranging && !store.selected.isEmpty {
                Button("다시 접기", action: refold)
            }
            HStack {
                Button("메뉴바 설정 열기") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!)
                }
                Spacer()
                Button("종료") { NSApp.terminate(nil) }
                Button("완료", action: close)
            }
        }
        .padding(16)
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// macOS 27 hides by per-app system switches, so the folder is edited as a
    /// list. Checking an app hides it at once; unchecking shows it again.
    private var nativeChoices: some View {
        let choices = store.appChoices
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("폴더에 넣을 앱").font(.headline)
                Spacer()
                Text("\(choices.filter(\.selected).count)개 선택")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if choices.isEmpty {
                Text("메뉴바 앱을 찾는 중입니다…").font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(choices) { choice in
                            Toggle(isOn: Binding(get: { choice.selected }, set: { toggleSelection(choice.id, $0) })) {
                                HStack(spacing: 8) {
                                    Image(nsImage: choice.icon).resizable()
                                        .renderingMode(choice.icon.isTemplate ? .template : .original)
                                        .scaledToFit().frame(width: 18, height: 18)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(choice.name).lineLimit(1)
                                        if let detail = choice.detail {
                                            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                    }
                                }
                            }
                            .toggleStyle(.checkbox)
                            .accessibilityLabel(choice.name)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(CGFloat(choices.count) * 34, 272))
            }
            Text("체크하면 메뉴바에서 숨기고 폴더에 넣습니다.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var legacyEditing: some View {
        Group {
            HStack {
                Button(store.layoutEditing ? "편집 완료하고 접기" : "항목 편집 시작") {
                    if store.layoutEditing { finishEditing() } else { beginEditing() }
                }
                Spacer()
                Text("폴더 항목 \(store.selected.count)개")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if store.layoutEditing {
                Text("⌘ 키를 누른 채 메뉴바 안에서 좌우로만 옮기세요.\n폴더 왼쪽은 폴더 안, 오른쪽은 항상 표시입니다.")
                    .font(.callout)
                Text("메뉴바 아래로 놓으면 macOS가 항목을 제거합니다.")
                    .foregroundStyle(.red).font(.caption)
            } else {
                Text("아이콘을 넣거나 뺄 때만 숨긴 항목을 펼칩니다.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
