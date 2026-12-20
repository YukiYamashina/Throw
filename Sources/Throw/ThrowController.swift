import AppKit
import Foundation
import Network
import ScreenCaptureKit
import SwiftUI

struct ShareableWindowItem: Identifiable, Hashable {
    let id: CGWindowID
    let appName: String
    let bundleID: String
    let title: String
    let frame: CGRect
    let window: SCWindow

    static func == (lhs: ShareableWindowItem, rhs: ShareableWindowItem) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    var displayLabel: String {
        if title.isEmpty || title == appName {
            return appName
        }
        return "\(appName) — \(title)"
    }
}

enum QualityPreset: String, CaseIterable, Identifiable {
    case p1080 = "1080p 60fps"
    case p720 = "720p 60fps"

    var id: String { rawValue }
    var maxWidth: Int { self == .p1080 ? 1920 : 1280 }
    var maxHeight: Int { self == .p1080 ? 1080 : 720 }
    var fps: Int { 60 }
    var bitrate: Int { self == .p1080 ? 10_000_000 : 6_000_000 }
}

@MainActor
@Observable
final class ThrowController {
    var windows: [ShareableWindowItem] = []
    var selectedWindowID: CGWindowID?

    var discoveredTVs: [DiscoveredTV] = []
    var selectedTVID: String?
    var manualHost: String {
        didSet { UserDefaults.standard.set(manualHost, forKey: "throw.manualHost") }
    }

    var captureAudio: Bool = true
    var showCursor: Bool = false
    var quality: QualityPreset = .p1080

    var isStreaming: Bool = false
    var isConnecting: Bool = false
    var statusMessage: String = "待機中"
    var errorMessage: String?
    var needsScreenRecordingPermission: Bool = false
    var activeResolution: String = ""
    var activeTargetName: String = ""
    var activeWindowName: String = ""
    var activeBundleID: String = ""

    private let discovery = TVDiscovery()
    private let client = StreamClient()
    private let capture = WindowCapture()
    private let encoder = VideoEncoder()
    private var activeWindow: SCWindow?
    private var captureStartTask: Task<Void, Never>?

    init() {
        self.manualHost = UserDefaults.standard.string(forKey: "throw.manualHost") ?? ""

        discovery.onUpdate = { [weak self] tvs in
            Task { @MainActor in
                guard let self else { return }
                self.discoveredTVs = tvs
                if self.selectedTVID == nil, let first = tvs.first {
                    self.selectedTVID = first.id
                }
            }
        }
        discovery.start()

        Task {
            await refreshWindows()
        }
    }

    var canStart: Bool {
        guard !isStreaming && !isConnecting else { return false }
        guard selectedWindow != nil else { return false }
        return selectedTV != nil || !trimmedManualHost.isEmpty
    }

    var selectedWindow: ShareableWindowItem? {
        windows.first { $0.id == selectedWindowID }
    }

    var selectedTV: DiscoveredTV? {
        discoveredTVs.first { $0.id == selectedTVID }
    }

    private var trimmedManualHost: String {
        manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func refreshWindows() async {
        if !CGPreflightScreenCaptureAccess() {
            needsScreenRecordingPermission = true
            windows = []
            return
        }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            needsScreenRecordingPermission = false
            errorMessage = nil
            let ownBundleID = Bundle.main.bundleIdentifier ?? "local.throw"
            let ignoredBundles: Set<String> = [
                ownBundleID,
                "com.apple.dock",
                "com.apple.controlcenter",
                "com.apple.notificationcenterui",
                "com.apple.WindowManager",
                "com.apple.SystemUIServer",
            ]

            let items: [ShareableWindowItem] = content.windows.compactMap { win in
                guard let app = win.owningApplication else { return nil }
                guard !ignoredBundles.contains(app.bundleIdentifier) else { return nil }
                guard win.windowLayer == 0 else { return nil }
                guard win.frame.width >= 120, win.frame.height >= 120 else { return nil }
                let title = (win.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let appName = app.applicationName.isEmpty ? app.bundleIdentifier : app.applicationName
                return ShareableWindowItem(
                    id: win.windowID,
                    appName: appName,
                    bundleID: app.bundleIdentifier,
                    title: title,
                    frame: win.frame,
                    window: win
                )
            }
            .sorted {
                if $0.appName != $1.appName {
                    return $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending
                }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }

            self.windows = items
            if let currentID = selectedWindowID, !items.contains(where: { $0.id == currentID }) {
                self.selectedWindowID = items.first?.id
            } else if selectedWindowID == nil {
                self.selectedWindowID = items.first?.id
            }
        } catch {
            needsScreenRecordingPermission = true
            errorMessage = "画面収録の権限が必要です"
        }
    }

    func requestScreenRecordingPermission() {
        _ = CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func startThrowing(window item: ShareableWindowItem? = nil) {
        let targetItem = item ?? selectedWindow
        guard let targetItem else { return }
        selectedWindowID = targetItem.id
        errorMessage = nil
        isConnecting = true
        activeWindow = targetItem.window
        activeWindowName = targetItem.displayLabel
        activeBundleID = targetItem.bundleID

        let targetHost = trimmedManualHost
        let useManual = selectedTV == nil && !targetHost.isEmpty

        if let tv = selectedTV, !useManual {
            activeTargetName = tv.name
            statusMessage = "\(tv.name) に接続中..."
            setupStreamCallbacks()
            client.connect(endpoint: tv.endpoint)
        } else if !targetHost.isEmpty {
            let (host, port) = Self.parseHostPort(targetHost)
            activeTargetName = host
            statusMessage = "\(host) に接続中..."
            setupStreamCallbacks()
            client.connect(host: host, port: port)
        } else {
            isConnecting = false
            errorMessage = "送り先の TV を選択するか IP アドレスを入力してください"
        }
    }

    var hasTarget: Bool {
        selectedTV != nil || !trimmedManualHost.isEmpty
    }

    var selectedTargetDisplayName: String {
        if let tv = selectedTV { return tv.name }
        if !trimmedManualHost.isEmpty { return trimmedManualHost }
        return "TV を選択"
    }

    func stopThrowing() {
        isConnecting = false
        isStreaming = false
        statusMessage = "待機中"
        activeResolution = ""
        activeWindow = nil

        captureStartTask?.cancel()
        captureStartTask = nil

        client.onStateChange = nil
        client.onFrameDropped = nil
        capture.onVideoFrame = nil
        capture.onAudioPCM = nil
        capture.onError = nil
        encoder.onEncodedFrame = nil
        encoder.onFormatChanged = nil

        client.disconnect()
        encoder.invalidate()
        Task {
            await capture.stop()
        }
    }

    private func setupStreamCallbacks() {
        let fps = quality.fps
        let bitrate = quality.bitrate
        let maxW = quality.maxWidth
        let maxH = quality.maxHeight
        let withAudio = captureAudio
        let withCursor = showCursor

        encoder.configure(fps: fps, bitrate: bitrate)

        let streamClient = self.client
        let videoEncoder = self.encoder
        streamClient.onFrameDropped = { [weak videoEncoder] in
            videoEncoder?.requestKeyframe()
        }

        encoder.onFormatChanged = { [weak self] w, h in
            let hello = ThrowProtocol.makeHello(width: UInt16(w), height: UInt16(h), fps: UInt16(fps))
            streamClient.sendControl(hello)
            Task { @MainActor in
                self?.activeResolution = "\(w)x\(h) @ \(fps)fps"
            }
        }

        encoder.onEncodedFrame = { isKeyframe, ptsUs, annexB in
            let packet = ThrowProtocol.makeVideoFrame(isKeyframe: isKeyframe, ptsUs: ptsUs, annexB: annexB)
            streamClient.sendVideoFrame(packet, isKeyframe: isKeyframe)
        }

        capture.onVideoFrame = { pixelBuffer, pts in
            videoEncoder.encode(pixelBuffer: pixelBuffer, pts: pts)
        }

        capture.onAudioPCM = { ptsUs, pcmData in
            let packet = ThrowProtocol.makeAudioPCM(ptsUs: ptsUs, pcm16LE: pcmData)
            streamClient.sendAudio(packet)
        }

        capture.onError = { [weak self] error in
            Task { @MainActor in
                self?.errorMessage = "キャプチャ停止: \(error.localizedDescription)"
                self?.stopThrowing()
            }
        }

        client.onStateChange = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .connecting:
                    self.isConnecting = true
                case .ready:
                    self.isConnecting = false
                    self.isStreaming = true
                    self.statusMessage = "\(self.activeTargetName) に配信中"
                    guard let win = self.activeWindow else { return }
                    self.captureStartTask?.cancel()
                    self.captureStartTask = Task { [weak self] in
                        do {
                            guard let self, !Task.isCancelled, self.isStreaming else { return }
                            let (w, h) = try await self.capture.start(
                                window: win,
                                maxWidth: maxW,
                                maxHeight: maxH,
                                fps: fps,
                                captureAudio: withAudio,
                                showCursor: withCursor
                            )
                            guard !Task.isCancelled, self.isStreaming else {
                                await self.capture.stop()
                                return
                            }
                            self.activeResolution = "\(w)x\(h) @ \(fps)fps"
                        } catch {
                            guard let self, !Task.isCancelled, self.isStreaming else { return }
                            self.errorMessage = "キャプチャ開始に失敗: \(error.localizedDescription)"
                            self.stopThrowing()
                        }
                    }
                case .failed(let msg):
                    self.errorMessage = "接続エラー: \(msg)"
                    self.stopThrowing()
                case .cancelled:
                    break
                }
            }
        }
    }

    private static func parseHostPort(_ input: String) -> (String, UInt16) {
        let parts = input.split(separator: ":", maxSplits: 1)
        if parts.count == 2, let port = UInt16(parts[1]) {
            return (String(parts[0]), port)
        }
        return (input, ThrowProtocol.defaultPort)
    }
}
