import AppKit
import ServiceManagement
import SwiftUI

@main
struct ThrowApp: App {
    @State private var controller = ThrowController()

    var body: some Scene {
        MenuBarExtra {
            ContentView(controller: controller)
        } label: {
            Image(systemName: controller.isStreaming ? "tv.inset.filled" : "tv")
        }
        .menuBarExtraStyle(.window)
    }
}

// MARK: - Root

struct ContentView: View {
    @Bindable var controller: ThrowController
    @State private var showManualHost = false

    var body: some View {
        VStack(spacing: 10) {
            HeaderCard(controller: controller)
            if !controller.isStreaming && !controller.isConnecting {
                WindowsCard(controller: controller)
                ReceiversCard(controller: controller, showManualHost: $showManualHost)
            }
            FooterBar(controller: controller, showManualHost: $showManualHost)
        }
        .padding(12)
        .frame(width: 360)
        .onAppear {
            showManualHost = controller.discoveredTVs.isEmpty || !controller.manualHost.isEmpty
            Task { await controller.refreshWindows() }
        }
        .animation(.smooth(duration: 0.2), value: controller.isStreaming)
        .animation(.smooth(duration: 0.2), value: controller.isConnecting)
    }
}

// MARK: - Header Card

struct HeaderCard: View {
    @Bindable var controller: ThrowController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if controller.isStreaming || controller.isConnecting {
                activeHeader
            } else {
                idleHeader
            }

            if controller.needsScreenRecordingPermission {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text("画面収録の権限が必要です")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Button("設定を開く") {
                            controller.requestScreenRecordingPermission()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                    Text("許可したあと、Throw を一度終了して起動し直してください。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else if let error = controller.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private var activeHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                appIcon(for: controller.activeBundleID)
                    .resizable()
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(controller.activeWindowName)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    Label(controller.activeTargetName, systemImage: "tv")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                StatusBadge(
                    label: controller.isStreaming ? "Live" : "Connecting",
                    symbol: controller.isStreaming ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right",
                    color: controller.isStreaming ? .green : .orange
                )
            }

            HStack(spacing: 12) {
                if !controller.activeResolution.isEmpty {
                    MetaPill(symbol: "rectangle.on.rectangle", text: controller.activeResolution)
                }
                MetaPill(
                    symbol: controller.captureAudio ? "speaker.wave.2.fill" : "speaker.slash.fill",
                    text: controller.captureAudio ? "音声オン" : "ミュート"
                )
                Spacer()
            }
        }
    }

    private var idleHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("送り先")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(controller.selectedTargetDisplayName)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(controller.quality.rawValue)
                    Text("·")
                    Text(controller.captureAudio ? "音声オン" : "音声オフ")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if controller.needsScreenRecordingPermission {
                StatusBadge(label: "Permission", symbol: "lock.fill", color: .orange)
            } else if controller.hasTarget {
                StatusBadge(label: "Ready", symbol: "checkmark.circle.fill", color: .blue)
            } else {
                StatusBadge(label: "Idle", symbol: "tv", color: .secondary)
            }
        }
    }
}

struct StatusBadge: View {
    let label: String
    let symbol: String
    let color: Color

    var body: some View {
        Label(label, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect(.regular.tint(color.opacity(0.75)), in: .capsule)
    }
}

struct MetaPill: View {
    let symbol: String
    let text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.system(.caption2, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }
}

// MARK: - Windows Card

struct WindowsCard: View {
    @Bindable var controller: ThrowController

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("ウィンドウ")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await controller.refreshWindows() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("ウィンドウ一覧を更新")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)

            if controller.needsScreenRecordingPermission {
                Text("画面収録を許可するとウィンドウ一覧が表示されます")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)
            } else if controller.windows.isEmpty {
                Text("選択できるウィンドウがありません")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 12)
            } else if controller.windows.count <= 6 {
                VStack(spacing: 2) {
                    ForEach(controller.windows) { item in
                        WindowRow(
                            item: item,
                            isSelected: controller.selectedWindowID == item.id,
                            canQuickThrow: controller.hasTarget,
                            onSelect: { controller.selectedWindowID = item.id },
                            onThrow: { controller.startThrowing(window: item) }
                        )
                    }
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(controller.windows) { item in
                            WindowRow(
                                item: item,
                                isSelected: controller.selectedWindowID == item.id,
                                canQuickThrow: controller.hasTarget,
                                onSelect: { controller.selectedWindowID = item.id },
                                onThrow: { controller.startThrowing(window: item) }
                            )
                        }
                    }
                }
                .frame(height: 230)
            }
        }
        .padding(8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}

struct WindowRow: View {
    let item: ShareableWindowItem
    let isSelected: Bool
    let canQuickThrow: Bool
    let onSelect: () -> Void
    let onThrow: () -> Void

    @State private var hovering = false

    private var sizeLabel: String {
        "\(Int(item.frame.width))×\(Int(item.frame.height))"
    }

    var body: some View {
        HStack(spacing: 10) {
            appIcon(for: item.bundleID)
                .resizable()
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.appName)
                    .font(.callout)
                    .lineLimit(1)
                if !item.title.isEmpty && item.title != item.appName {
                    Text(item.title)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if hovering && canQuickThrow {
                Button {
                    onThrow()
                } label: {
                    Label("TV に映す", systemImage: "play.fill")
                        .labelStyle(.iconOnly)
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("\(item.appName) を TV に映す")
                .transition(.opacity.combined(with: .scale))
            } else {
                Text(sizeLabel)
                    .font(.system(.caption, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : .primary.opacity(hovering ? 0.08 : 0))
        )
        .contentShape(.rect)
        .onTapGesture { onSelect() }
        .onHover { h in withAnimation(.snappy(duration: 0.15)) { hovering = h } }
    }
}

// MARK: - Receivers Card

struct ReceiversCard: View {
    @Bindable var controller: ThrowController
    @Binding var showManualHost: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Android TV")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        showManualHost.toggle()
                    }
                } label: {
                    Image(systemName: showManualHost ? "chevron.up" : "plus")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("IP アドレスを手入力")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            if !controller.discoveredTVs.isEmpty {
                ForEach(controller.discoveredTVs) { tv in
                    TVRow(
                        tv: tv,
                        isSelected: controller.selectedTVID == tv.id,
                        onSelect: {
                            controller.selectedTVID = (controller.selectedTVID == tv.id) ? nil : tv.id
                        }
                    )
                }
            } else if !showManualHost {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("同じネットワークの TV を探しています...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }

            if showManualHost {
                HStack(spacing: 8) {
                    Image(systemName: "network")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                    TextField("IP アドレス（例: 192.168.1.50）", text: $controller.manualHost)
                        .textFieldStyle(.plain)
                        .font(.system(.callout, design: .monospaced))
                        .onChange(of: controller.manualHost) { _, newValue in
                            if !newValue.trimmingCharacters(in: .whitespaces).isEmpty {
                                controller.selectedTVID = nil
                            }
                        }
                    if !controller.manualHost.isEmpty {
                        Button {
                            controller.manualHost = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                .padding(.top, 2)
            }
        }
        .padding(8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}

struct TVRow: View {
    let tv: DiscoveredTV
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isSelected ? "tv.inset.filled" : "tv")
                .font(.callout)
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .frame(width: 22)

            Text(tv.name)
                .font(.callout)
                .lineLimit(1)

            Spacer()

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isSelected ? Color.accentColor.opacity(0.18) : .primary.opacity(hovering ? 0.08 : 0))
        )
        .contentShape(.rect)
        .onTapGesture { onSelect() }
        .onHover { h in withAnimation(.snappy(duration: 0.15)) { hovering = h } }
    }
}

// MARK: - Footer

struct FooterBar: View {
    @Bindable var controller: ThrowController
    @Binding var showManualHost: Bool
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        HStack {
            if controller.isStreaming || controller.isConnecting {
                Button(role: .destructive) {
                    controller.stopThrowing()
                } label: {
                    Label("配信を停止", systemImage: "stop.fill")
                }
                .tint(.red)
            } else {
                Button {
                    controller.startThrowing()
                } label: {
                    Label("TV に映す", systemImage: "play.fill")
                }
                .disabled(!controller.canStart)
            }

            Spacer()

            Menu {
                Picker("画質", selection: $controller.quality) {
                    ForEach(QualityPreset.allCases) { preset in
                        Text(preset.rawValue).tag(preset)
                    }
                }
                Toggle("音声を送る", isOn: $controller.captureAudio)
                Toggle("カーソルを表示", isOn: $controller.showCursor)
                Divider()
                Button(showManualHost ? "IP 入力欄を隠す" : "IP アドレスを手入力...") {
                    showManualHost.toggle()
                }
                Toggle("ログイン時に開く", isOn: Binding(
                    get: { openAtLogin },
                    set: { on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            NSAlert(error: error).runModal()
                        }
                        openAtLogin = SMAppService.mainApp.status == .enabled
                    }
                ))
                Divider()
                Button("Throw を終了") {
                    controller.stopThrowing()
                    NSApp.terminate(nil)
                }
            } label: {
                Label("その他", systemImage: "ellipsis")
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .buttonStyle(.glass)
        .controlSize(.regular)
    }
}

// MARK: - Helpers

private func appIcon(for bundleID: String) -> Image {
    if !bundleID.isEmpty,
       let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    {
        return Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
    }
    return Image(systemName: "macwindow")
}
