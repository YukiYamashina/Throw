import CoreAudio
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

final class WindowCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private let videoQueue = DispatchQueue(label: "local.throw.capture.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "local.throw.capture.audio", qos: .userInteractive)

    var onVideoFrame: (@Sendable (CVPixelBuffer, CMTime) -> Void)?
    var onAudioPCM: (@Sendable (Int64, Data) -> Void)?
    var onError: (@Sendable (Error) -> Void)?

    @MainActor
    func start(window: SCWindow, maxWidth: Int, maxHeight: Int, fps: Int, captureAudio: Bool, showCursor: Bool) async throws -> (width: Int, height: Int) {
        await stop()

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let (targetW, targetH) = Self.computeOutputSize(
            windowFrame: window.frame,
            scale: 2.0,
            maxWidth: maxWidth,
            maxHeight: maxHeight
        )

        let config = SCStreamConfiguration()
        config.width = targetW
        config.height = targetH
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.showsCursor = showCursor
        config.queueDepth = 3
        config.capturesAudio = captureAudio
        if captureAudio {
            config.sampleRate = Int(ThrowProtocol.audioSampleRate)
            config.channelCount = Int(ThrowProtocol.audioChannels)
        }

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        if captureAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }
        try await stream.startCapture()
        self.stream = stream
        return (targetW, targetH)
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
    }

    static func computeOutputSize(windowFrame: CGRect, scale: CGFloat, maxWidth: Int, maxHeight: Int) -> (Int, Int) {
        let rawW = max(windowFrame.width * scale, 320)
        let rawH = max(windowFrame.height * scale, 240)
        let fitScale = min(1.0, min(CGFloat(maxWidth) / rawW, CGFloat(maxHeight) / rawH))
        var w = Int((rawW * fitScale).rounded()) & ~1
        var h = Int((rawH * fitScale).rounded()) & ~1
        w = max(w, 320)
        h = max(h, 240)
        return (w, h)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard CMSampleBufferIsValid(sampleBuffer) else { return }
        switch type {
        case .screen:
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let statusRaw = attachments.first?[.status] as? Int,
                  let status = SCFrameStatus(rawValue: statusRaw),
                  status == .complete
            else { return }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            onVideoFrame?(pixelBuffer, pts)

        case .audio:
            guard let pcmData = Self.extractInt16InterleavedPCM(from: sampleBuffer), !pcmData.isEmpty else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let ptsUs = pts.isValid ? Int64(CMTimeGetSeconds(pts) * 1_000_000.0) : 0
            onAudioPCM?(ptsUs, pcmData)

        case .microphone:
            break

        @unknown default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError?(error)
    }

    private static func extractInt16InterleavedPCM(from sampleBuffer: CMSampleBuffer) -> Data? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)
        else { return nil }
        let asbd = asbdPtr.pointee
        let numSamples = CMSampleBufferGetNumSamples(sampleBuffer)
        guard numSamples > 0 else { return nil }

        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let channels = Int(asbd.mChannelsPerFrame)
        guard channels >= 1 else { return nil }

        var blockBuffer: CMBlockBuffer?
        let bufferListSize = MemoryLayout<AudioBufferList>.size + max(0, channels - 1) * MemoryLayout<AudioBuffer>.size
        let rawList = UnsafeMutableRawPointer.allocate(byteCount: bufferListSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawList.deallocate() }
        let ablPtr = rawList.bindMemory(to: AudioBufferList.self, capacity: 1)

        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: bufferListSize,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return nil }

        let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        guard buffers.count >= 1 else { return nil }
        var outData = Data(count: numSamples * 2 * MemoryLayout<Int16>.size)
        var converted = false

        outData.withUnsafeMutableBytes { outRaw in
            let dst = outRaw.bindMemory(to: Int16.self)
            if isFloat && isNonInterleaved {
                guard let ch0Data = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return }
                let ch1Data = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : ch0Data
                guard let ch1 = ch1Data else { return }
                for i in 0..<numSamples {
                    dst[i * 2] = floatToInt16(ch0Data[i])
                    dst[i * 2 + 1] = floatToInt16(ch1[i])
                }
                converted = true
            } else if isFloat && !isNonInterleaved {
                guard let src = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return }
                if channels == 1 {
                    for i in 0..<numSamples {
                        let s = floatToInt16(src[i])
                        dst[i * 2] = s
                        dst[i * 2 + 1] = s
                    }
                    converted = true
                } else {
                    for i in 0..<numSamples {
                        dst[i * 2] = floatToInt16(src[i * channels])
                        dst[i * 2 + 1] = floatToInt16(src[i * channels + 1])
                    }
                    converted = true
                }
            } else if !isFloat && !isNonInterleaved && asbd.mBitsPerChannel == 16 {
                guard let src = buffers[0].mData?.assumingMemoryBound(to: Int16.self),
                      let base = outRaw.baseAddress
                else { return }
                if channels == 2 {
                    memcpy(base, src, numSamples * 4)
                    converted = true
                } else if channels == 1 {
                    for i in 0..<numSamples {
                        let s = src[i]
                        dst[i * 2] = s
                        dst[i * 2 + 1] = s
                    }
                    converted = true
                }
            }
        }
        return converted ? outData : nil
    }

    @inline(__always)
    private static func floatToInt16(_ value: Float) -> Int16 {
        let clamped = max(-1.0, min(1.0, value))
        return Int16((clamped * 32767.0).rounded())
    }
}
