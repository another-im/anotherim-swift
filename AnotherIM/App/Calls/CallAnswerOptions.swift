/// How a ringing call may be answered in the app's own call screen. On iOS
/// CallKit's screen answers it as offered, and the app's Answer does the
/// same; on the Mac, where the app's screen is the only one, a video call
/// is answered either with the camera off (Answer) or on (Answer with
/// video).
enum CallAnswerOptions {
    /// Whether the screen shows Answer with video beside Answer.
    static func offersAnswerWithVideo(offered video: Bool, platform: AppPushConfiguration.Platform = .current) -> Bool {
        platform == .macCatalyst && video
    }

    /// The camera choice `CallsModel.accept(sid:video:)` is given for an
    /// answer: nil (as offered) on iOS, else what was chosen.
    static func answerVideo(offered video: Bool, withVideo: Bool, platform: AppPushConfiguration.Platform = .current) -> Bool? {
        guard offersAnswerWithVideo(offered: video, platform: platform) else { return nil }
        return withVideo
    }
}

extension CallScreen {
    static func offersAnswerWithVideo(offered video: Bool) -> Bool {
        CallAnswerOptions.offersAnswerWithVideo(offered: video)
    }

    static func answerVideo(offered video: Bool, withVideo: Bool) -> Bool? {
        CallAnswerOptions.answerVideo(offered: video, withVideo: withVideo)
    }
}
