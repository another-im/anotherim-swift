import AVFoundation

extension CallAudioRoute {
    /// where the system sends the call's sound: the earpiece alone, the loudspeaker, or anything else (a headset,
    /// bluetooth, a car, airplay); no route at all is not held to the ear
    init(outputs: [AVAudioSession.Port]) {
        if !outputs.isEmpty, outputs.allSatisfy({ $0 == .builtInReceiver }) {
            self = .receiver
        } else if outputs.isEmpty || outputs.allSatisfy({ $0 == .builtInSpeaker }) {
            self = .speaker
        } else {
            self = .headset
        }
    }

    /// a Mac has no earpiece: its sound is always in the room
    static let isAlwaysSpeaker = ProcessInfo.processInfo.isMacCatalystApp

    static func current(_ outputs: [AVAudioSession.Port]) -> CallAudioRoute {
        isAlwaysSpeaker ? .speaker : CallAudioRoute(outputs: outputs)
    }

    /// the route a speaker switched on or off is heard on before the system says it again
    func choosingSpeaker(_ on: Bool) -> CallAudioRoute {
        if on || Self.isAlwaysSpeaker { return .speaker }
        return self == .headset ? .headset : .receiver
    }
}
