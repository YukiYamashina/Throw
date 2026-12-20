import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

final class VideoEncoder: @unchecked Sendable {
    private var session: VTCompressionSession?
    private var configuredWidth: Int32 = 0
    private var configuredHeight: Int32 = 0
    private var fps: Int = 60
    private var bitrate: Int = 10_000_000
    private var forceNextKeyframe = true

    var onEncodedFrame: (@Sendable (_ isKeyframe: Bool, _ ptsUs: Int64, _ annexB: Data) -> Void)?
    var onFormatChanged: (@Sendable (_ width: Int, _ height: Int) -> Void)?

    func configure(fps: Int, bitrate: Int) {
        self.fps = fps
        self.bitrate = bitrate
    }

    func requestKeyframe() {
        forceNextKeyframe = true
    }

    func encode(pixelBuffer: CVPixelBuffer, pts: CMTime) {
        let width = Int32(CVPixelBufferGetWidth(pixelBuffer))
        let height = Int32(CVPixelBufferGetHeight(pixelBuffer))
        guard width > 0, height > 0 else { return }

        if session == nil || width != configuredWidth || height != configuredHeight {
            recreateSession(width: width, height: height)
        }
        guard let session else { return }

        var frameProps: CFDictionary?
        if forceNextKeyframe {
            forceNextKeyframe = false
            frameProps = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
        }

        let callback = onEncodedFrame
        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: CMTime(value: 1, timescale: CMTimeScale(fps)),
            frameProperties: frameProps,
            infoFlagsOut: nil
        ) { status, _, sampleBuffer in
            guard status == noErr, let sampleBuffer else { return }
            Self.handleEncoded(sampleBuffer: sampleBuffer, callback: callback)
        }

        if status != noErr {
            // Recreate on encoder error (e.g. hardware reset)
            invalidate()
        }
    }

    func invalidate() {
        if let session {
            VTCompressionSessionInvalidate(session)
        }
        session = nil
        configuredWidth = 0
        configuredHeight = 0
    }

    private func recreateSession(width: Int32, height: Int32) {
        invalidate()
        var newSession: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &newSession
        )
        guard status == noErr, let newSession else { return }

        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Main_AutoLevel)
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: fps as CFNumber)
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: (fps * 2) as CFNumber)
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: 2.0 as CFNumber)
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
        let bytesPerSec = max(bitrate / 4, 250_000)
        VTSessionSetProperty(newSession, key: kVTCompressionPropertyKey_DataRateLimits, value: [bytesPerSec, 1] as CFArray)
        VTCompressionSessionPrepareToEncodeFrames(newSession)

        self.session = newSession
        self.configuredWidth = width
        self.configuredHeight = height
        self.forceNextKeyframe = true
        onFormatChanged?(Int(width), Int(height))
    }

    private static func handleEncoded(
        sampleBuffer: CMSampleBuffer,
        callback: (@Sendable (Bool, Int64, Data) -> Void)?
    ) {
        guard let callback else { return }
        guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }

        var isKeyframe = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first,
           let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool
        {
            isKeyframe = !notSync
        }

        var nalHeaderLength: Int32 = 4
        var paramSetCount: Int = 0
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            formatDesc,
            parameterSetIndex: 0,
            parameterSetPointerOut: nil,
            parameterSetSizeOut: nil,
            parameterSetCountOut: &paramSetCount,
            nalUnitHeaderLengthOut: &nalHeaderLength
        )

        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let blockStatus = CMBlockBufferGetDataPointer(
            dataBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        )
        guard blockStatus == kCMBlockBufferNoErr, let basePtr = dataPointer, totalLength > 0 else { return }

        let startCode: [UInt8] = [0x00, 0x00, 0x00, 0x01]
        var annexB = Data(capacity: totalLength + 128)

        if isKeyframe {
            for idx in 0..<paramSetCount {
                var psPtr: UnsafePointer<UInt8>?
                var psSize = 0
                let psStatus = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    formatDesc,
                    parameterSetIndex: idx,
                    parameterSetPointerOut: &psPtr,
                    parameterSetSizeOut: &psSize,
                    parameterSetCountOut: nil,
                    nalUnitHeaderLengthOut: nil
                )
                if psStatus == noErr, let psPtr, psSize > 0 {
                    annexB.append(contentsOf: startCode)
                    annexB.append(psPtr, count: psSize)
                }
            }
        }

        let headerLen = Int(nalHeaderLength)
        var offset = 0
        while offset + headerLen <= totalLength {
            var nalLen = 0
            for i in 0..<headerLen {
                nalLen = (nalLen << 8) | Int(UInt8(bitPattern: basePtr[offset + i]))
            }
            offset += headerLen
            guard nalLen > 0, offset + nalLen <= totalLength else { break }

            annexB.append(contentsOf: startCode)
            basePtr.advanced(by: offset).withMemoryRebound(to: UInt8.self, capacity: nalLen) { ptr in
                annexB.append(ptr, count: nalLen)
            }
            offset += nalLen
        }

        guard !annexB.isEmpty else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let ptsUs = pts.isValid ? Int64(CMTimeGetSeconds(pts) * 1_000_000.0) : 0
        callback(isKeyframe, ptsUs, annexB)
    }
}
