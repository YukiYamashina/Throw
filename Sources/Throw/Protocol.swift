import Foundation

enum ThrowProtocol {
    static let serviceType = "_throw._tcp"
    static let defaultPort: UInt16 = 53210
    static let audioSampleRate: UInt32 = 48_000
    static let audioChannels: UInt8 = 2

    enum PacketType: UInt8 {
        case hello = 0x01
        case videoFrame = 0x02
        case audioPCM = 0x03
        case ping = 0x04
    }

    static func makePacket(type: PacketType, payload: Data) -> Data {
        var packet = Data(capacity: 5 + payload.count)
        packet.append(type.rawValue)
        var length = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &length) { packet.append(contentsOf: $0) }
        packet.append(payload)
        return packet
    }

    static func makeHello(width: UInt16, height: UInt16, fps: UInt16) -> Data {
        var payload = Data(capacity: 11)
        var w = width.bigEndian
        var h = height.bigEndian
        var f = fps.bigEndian
        var sr = audioSampleRate.bigEndian
        withUnsafeBytes(of: &w) { payload.append(contentsOf: $0) }
        withUnsafeBytes(of: &h) { payload.append(contentsOf: $0) }
        withUnsafeBytes(of: &f) { payload.append(contentsOf: $0) }
        withUnsafeBytes(of: &sr) { payload.append(contentsOf: $0) }
        payload.append(audioChannels)
        return makePacket(type: .hello, payload: payload)
    }

    static func makeVideoFrame(isKeyframe: Bool, ptsUs: Int64, annexB: Data) -> Data {
        var payload = Data(capacity: 9 + annexB.count)
        payload.append(isKeyframe ? 1 : 0)
        var pts = ptsUs.bigEndian
        withUnsafeBytes(of: &pts) { payload.append(contentsOf: $0) }
        payload.append(annexB)
        return makePacket(type: .videoFrame, payload: payload)
    }

    static func makeAudioPCM(ptsUs: Int64, pcm16LE: Data) -> Data {
        var payload = Data(capacity: 8 + pcm16LE.count)
        var pts = ptsUs.bigEndian
        withUnsafeBytes(of: &pts) { payload.append(contentsOf: $0) }
        payload.append(pcm16LE)
        return makePacket(type: .audioPCM, payload: payload)
    }
}
