import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: Assistant
    @ObservedObject var editor: PointEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            TabView {
                smartKeys.tabItem { Text("智能键位") }
                customKeys.tabItem { Text("自定义点位") }
            }
            HStack(spacing: 12) {
                status(model.accessibility, "辅助功能", action: model.requestAccessibility)
                status(model.screenRecording, "屏幕录制", action: model.requestScreen)
                Spacer()
                if !model.message.isEmpty {
                    Text(model.message).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .font(.callout)
        }
        .padding(20)
        .frame(minWidth: 720, minHeight: 490)
        .onDisappear { stopRecording() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading) {
                Text("明日方舟键位助手").font(.title2.weight(.semibold))
                Text("仅在《明日方舟》位于前台时响应。").foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("启用", isOn: $model.configuration.enabled)
            Toggle("登录时启动", isOn: Binding(get: { model.loginEnabled }, set: model.setLogin))
        }
    }

    private var smartKeys: some View {
        VStack(alignment: .leading, spacing: 15) {
            ForEach($model.configuration.smart) { $binding in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(binding.action.rawValue).fontWeight(.medium)
                        Text(binding.action.description).foregroundStyle(.secondary)
                    }
                    Spacer()
                    keyButton(id: binding.action.rawValue, key: $binding.key)
                }
                Divider()
            }
            Text("点击键位后按下新键。已绑定的自定义点位在对应场景优先执行。")
                .font(.callout).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(18)
    }

    private var customKeys: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    let entry = ClickBinding()
                    model.configuration.custom.append(entry)
                    editor.picking = entry.id
                    model.updatePreview()
                } label: { Label("添加点位", systemImage: "plus") }
                Button("刷新游戏画面", action: model.updatePreview).disabled(model.previewLoading)
                Button("打开游戏", action: model.openGame)
                Spacer()
                if model.previewLoading { ProgressView().controlSize(.small) }
            }
            HStack(alignment: .top, spacing: 14) {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach($model.configuration.custom) { $entry in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    TextField("点位名称", text: $entry.name)
                                    Button {
                                        let id = entry.id
                                        if editor.picking == id { editor.picking = nil }
                                        if editor.recording == id.uuidString { stopRecording() }
                                        model.configuration.custom.removeAll { $0.id == id }
                                    } label: {
                                        Image(systemName: "trash")
                                    }.help("删除点位")
                                }
                                HStack {
                                    Picker("场景", selection: $entry.scope) {
                                        ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
                                    }.labelsHidden().fixedSize()
                                    keyButton(id: entry.id.uuidString, key: $entry.key)
                                }
                                Button(editor.picking == entry.id ? "在右侧画面中取点" : entry.point == nil
                                       ? "选取点位" : "重新选取点位") {
                                    editor.picking = entry.id
                                    if model.preview == nil { model.updatePreview() }
                                }
                                if let key = entry.key, model.configuration.custom.filter({
                                    $0.key?.identity == key.identity && $0.scope == entry.scope
                                }).count > 1 {
                                    Text("同键同场景以列表中最后一个点位为准。")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(8)
                            .background(editor.picking == entry.id ? Color.accentColor.opacity(0.12) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
                .frame(width: 255)
                preview
            }
            Text("点位会随游戏窗口等比例调整。战斗点位也适用于选中干员时，除非该键有单独的选中干员点位。")
                .font(.callout).foregroundStyle(.secondary)
        }.padding(14)
    }

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.09))
            if let image = model.preview {
                GeometryReader { geometry in
                    let aspect = Double(image.width) / Double(image.height)
                    let width = min(geometry.size.width, geometry.size.height * aspect)
                    let height = width / aspect
                    ZStack {
                        Image(decorative: image, scale: 1).resizable()
                        ForEach(model.configuration.custom) { entry in
                            if let point = entry.point {
                                Text(entry.key?.label ?? "•")
                                    .font(.caption.bold()).padding(4)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.accentColor, lineWidth: 1))
                                    .position(x: width * point.x, y: height * point.y)
                                    .allowsHitTesting(false)
                            }
                        }
                        if editor.picking != nil {
                            PointPicker { location in
                                guard let id = editor.picking,
                                      let index = model.configuration.custom.firstIndex(where: { $0.id == id }) else { return }
                                model.configuration.custom[index].x = location.x
                                model.configuration.custom[index].y = location.y
                                editor.picking = nil
                            }
                        }
                    }
                    .frame(width: width, height: height)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }.padding(8)
            } else {
                Text("打开游戏后刷新画面，就可以直接在预览中取点。")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).padding()
            }
        }
    }

    private func status(_ allowed: Bool, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: allowed ? "checkmark.circle" : "exclamationmark.circle")
        }.disabled(allowed)
    }

    private func keyButton(id: String, key: Binding<Shortcut?>) -> some View {
        HStack(spacing: 6) {
            Button(editor.recording == id ? "按一个键…" : key.wrappedValue?.label ?? "设定按键") {
                stopRecording()
                editor.recording = id
                editor.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    key.wrappedValue = Shortcut(event: event)
                    stopRecording()
                    return nil
                }
            }.frame(minWidth: 95)
            Button {
                if editor.recording == id { stopRecording() }
                key.wrappedValue = nil
            } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless).help("清除按键")
                .disabled(key.wrappedValue == nil)
        }
    }

    private func stopRecording() {
        if let monitor = editor.monitor { NSEvent.removeMonitor(monitor) }
        editor.monitor = nil
        editor.recording = nil
    }
}

final class PointEditor: ObservableObject {
    @Published var recording: String?
    @Published var picking: UUID?
    var monitor: Any?
}

private struct PointPicker: NSViewRepresentable {
    let picked: (CGPoint) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.picked = picked }

    final class Surface: NSView {
        var picked: ((CGPoint) -> Void)?
        override var isFlipped: Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .crosshair)
        }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.contains(point), bounds.width > 0, bounds.height > 0 else { return }
            picked?(CGPoint(x: point.x / bounds.width, y: point.y / bounds.height))
        }
    }
}
