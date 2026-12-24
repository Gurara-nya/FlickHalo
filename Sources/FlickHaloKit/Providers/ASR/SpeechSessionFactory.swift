import Foundation

package typealias SpeechSessionFactory = @MainActor (
    AppSettings, @escaping @Sendable (SpeechStreamEvent) -> Void
) async throws -> SpeechStreamSession

@MainActor
package enum SpeechSessions {
    package static func start(
        settings: AppSettings,
        onEvent: @escaping @Sendable (SpeechStreamEvent) -> Void
    ) async throws -> SpeechStreamSession {
        let backend = settings.asrBackend
        let locale = settings.speechLocaleIdentifier
        let vocabulary = settings.vocabularyTerms
        let realtime = backend == .openAIRealtime
        let key = realtime ? settings.openAIAPIKey : settings.activeCloudASRAPIKey
        let baseURL = realtime ? settings.openAIBaseURL : settings.activeCloudASRBaseURL
        let model = realtime ? settings.openAITranscribeModel : settings.activeCloudASRModel
        if backend != .appleSpeech && key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw OpenAISpeechError.missingAPIKey
        }

        guard await AudioCaptureEngine.requestMicrophonePermission() else {
            throw AudioCaptureError.microphonePermissionDenied
        }
        try Task.checkCancellation()
        if backend == .appleSpeech, #available(macOS 26.0, *),
           let session = try await OnDeviceSpeechSession.startIfInstalled(
                localeIdentifier: locale, terms: vocabulary, onEvent: onEvent
           ) {
            return session
        }
        var canPreview = false
        if !realtime {
            canPreview = await AppleSpeechStreamSession.requestAuthorization()
            try Task.checkCancellation()
        }
        if backend == .appleSpeech {
            guard canPreview else { throw AppleSpeechError.permissionDenied }
            let session = AppleSpeechStreamSession(
                localeIdentifier: locale, contextualStrings: vocabulary, onEvent: onEvent
            )
            try session.start()
            return session
        }

        let session = OpenAISpeechStreamSession(
            mode: realtime ? .realtimeWebSocket : .hybridTranscribeREST,
            apiKey: key, baseURL: baseURL, model: model, languageHint: locale,
            vocabularyTerms: vocabulary, enableLocalPreviewFallback: canPreview, onEvent: onEvent
        )
        try session.start()
        return session
    }
}
