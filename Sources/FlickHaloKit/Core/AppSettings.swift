import CoreGraphics
import Foundation
import Observation

@Observable
@MainActor
public final class AppSettings {
    private let defaults: UserDefaults
    private let credentialStore: CredentialStore

    // MARK: - ASR Settings
    /// Empty follows the current system default when opening an input.
    public var microphoneID: String {
        didSet { defaults.set(microphoneID, forKey: Keys.microphoneID) }
    }

    public var asrBackend: ASRBackend {
        didSet { defaults.set(asrBackend.rawValue, forKey: Keys.asrBackend) }
    }

    public var cloudASRPreset: CloudASRPreset {
        didSet { defaults.set(cloudASRPreset.rawValue, forKey: Keys.cloudASRPreset) }
    }

    public var siliconFlowASRBaseURL: String {
        didSet { defaults.set(siliconFlowASRBaseURL, forKey: Keys.siliconFlowASRBaseURL) }
    }

    public var siliconFlowASRModel: String {
        didSet { defaults.set(siliconFlowASRModel, forKey: Keys.siliconFlowASRModel) }
    }

    public var groqASRBaseURL: String {
        didSet { defaults.set(groqASRBaseURL, forKey: Keys.groqASRBaseURL) }
    }

    public var groqASRModel: String {
        didSet { defaults.set(groqASRModel, forKey: Keys.groqASRModel) }
    }

    public var customASRBaseURL: String {
        didSet { defaults.set(customASRBaseURL, forKey: Keys.customASRBaseURL) }
    }

    public var customASRModel: String {
        didSet { defaults.set(customASRModel, forKey: Keys.customASRModel) }
    }

    public var speechLocaleIdentifier: String {
        didSet { defaults.set(speechLocaleIdentifier, forKey: Keys.speechLocale) }
    }

    public var autoStopOnSilence: Bool {
        didSet { defaults.set(autoStopOnSilence, forKey: Keys.autoStopOnSilence) }
    }

    public var silenceDurationSeconds: Double {
        didSet { defaults.set(silenceDurationSeconds, forKey: Keys.silenceDurationSeconds) }
    }

    // MARK: - LLM Settings
    public var llmPreset: LLMProviderPreset {
        didSet { defaults.set(llmPreset.rawValue, forKey: Keys.llmPreset) }
    }

    public var deepSeekBaseURL: String {
        didSet { defaults.set(deepSeekBaseURL, forKey: Keys.deepSeekBaseURL) }
    }

    public var deepSeekModel: String {
        didSet { defaults.set(deepSeekModel, forKey: Keys.deepSeekModel) }
    }

    public var openAIBaseURL: String {
        didSet { defaults.set(openAIBaseURL, forKey: Keys.openAIBaseURL) }
    }

    public var openAIModel: String {
        didSet { defaults.set(openAIModel, forKey: Keys.openAIModel) }
    }

    public var openAITranscribeModel: String {
        didSet { defaults.set(openAITranscribeModel, forKey: Keys.openAITranscribeModel) }
    }

    public var customBaseURL: String {
        didSet { defaults.set(customBaseURL, forKey: Keys.customBaseURL) }
    }

    public var customModel: String {
        didSet { defaults.set(customModel, forKey: Keys.customModel) }
    }

    public var autoPolishAfterDictation: Bool {
        didSet { defaults.set(autoPolishAfterDictation, forKey: Keys.autoPolishAfterDictation) }
    }

    public var customVocabulary: String {
        didSet { defaults.set(customVocabulary, forKey: Keys.customVocabulary) }
    }

    public var replacementRules: [VoiceReplacementRule] {
        didSet { saveCodable(replacementRules, forKey: Keys.replacementRules) }
    }

    public var customQuickActions: [CustomQuickAction] {
        didSet { saveCodable(customQuickActions, forKey: Keys.customQuickActions) }
    }

    // MARK: - Touch UX & Panel Position Settings
    public var touchScaleMode: TouchScaleMode {
        didSet { defaults.set(touchScaleMode.rawValue, forKey: Keys.touchScaleMode) }
    }

    package var orbMoveDelay: Double {
        didSet { defaults.set(orbMoveDelay, forKey: Keys.orbMoveDelay) }
    }

    package var orbWheel: OrbWheelConfiguration {
        didSet { saveCodable(orbWheel, forKey: Keys.orbWheel) }
    }

    public var collapseAfterInject: Bool {
        didSet { defaults.set(collapseAfterInject, forKey: Keys.collapseAfterInject) }
    }

    public var showMiniTouchBarInPod: Bool {
        didSet { defaults.set(showMiniTouchBarInPod, forKey: Keys.showMiniTouchBarInPod) }
    }

    public var idleOrbOpacity: Double {
        didSet { defaults.set(idleOrbOpacity, forKey: Keys.idleOrbOpacity) }
    }

    public var snippets: [QuickSnippet] {
        didSet { saveCodable(snippets, forKey: Keys.snippets) }
    }

    public var savedOrbCenter: CGPoint? {
        get {
            guard defaults.object(forKey: Keys.savedOrbCenterX) != nil,
                  defaults.object(forKey: Keys.savedOrbCenterY) != nil else {
                return nil
            }
            return CGPoint(
                x: defaults.double(forKey: Keys.savedOrbCenterX),
                y: defaults.double(forKey: Keys.savedOrbCenterY)
            )
        }
        set {
            if let pt = newValue {
                defaults.set(Double(pt.x), forKey: Keys.savedOrbCenterX)
                defaults.set(Double(pt.y), forKey: Keys.savedOrbCenterY)
            } else {
                defaults.removeObject(forKey: Keys.savedOrbCenterX)
                defaults.removeObject(forKey: Keys.savedOrbCenterY)
            }
        }
    }

    // MARK: - Credentials
    public var deepSeekAPIKey: String {
        didSet { credentialStore.setAPIKey(deepSeekAPIKey, for: .deepSeekAPIKey) }
    }

    public var openAIAPIKey: String {
        didSet { credentialStore.setAPIKey(openAIAPIKey, for: .openAIAPIKey) }
    }

    public var customAPIKey: String {
        didSet { credentialStore.setAPIKey(customAPIKey, for: .customAPIKey) }
    }

    public var siliconFlowAPIKey: String {
        didSet { credentialStore.setAPIKey(siliconFlowAPIKey, for: .siliconFlowAPIKey) }
    }

    public var groqAPIKey: String {
        didSet { credentialStore.setAPIKey(groqAPIKey, for: .groqAPIKey) }
    }

    public var customASRAPIKey: String {
        didSet { credentialStore.setAPIKey(customASRAPIKey, for: .customASRAPIKey) }
    }

    public init(defaults: UserDefaults = .standard, credentialStore: CredentialStore = .shared) {
        self.defaults = defaults
        self.credentialStore = credentialStore

        self.microphoneID = defaults.string(forKey: Keys.microphoneID) ?? ""
        self.asrBackend = ASRBackend(rawValue: defaults.string(forKey: Keys.asrBackend) ?? "") ?? .appleSpeech
        self.cloudASRPreset = CloudASRPreset(rawValue: defaults.string(forKey: Keys.cloudASRPreset) ?? "") ?? .openAI
        self.siliconFlowASRBaseURL = defaults.string(forKey: Keys.siliconFlowASRBaseURL) ?? CloudASRPreset.siliconFlow.defaultBaseURL
        self.siliconFlowASRModel = defaults.string(forKey: Keys.siliconFlowASRModel) ?? CloudASRPreset.siliconFlow.defaultModel
        self.groqASRBaseURL = defaults.string(forKey: Keys.groqASRBaseURL) ?? CloudASRPreset.groq.defaultBaseURL
        self.groqASRModel = defaults.string(forKey: Keys.groqASRModel) ?? CloudASRPreset.groq.defaultModel
        self.customASRBaseURL = defaults.string(forKey: Keys.customASRBaseURL) ?? CloudASRPreset.custom.defaultBaseURL
        self.customASRModel = defaults.string(forKey: Keys.customASRModel) ?? CloudASRPreset.custom.defaultModel

        self.speechLocaleIdentifier = defaults.string(forKey: Keys.speechLocale) ?? "zh-CN"
        self.autoStopOnSilence = defaults.object(forKey: Keys.autoStopOnSilence) as? Bool ?? false
        self.silenceDurationSeconds = defaults.object(forKey: Keys.silenceDurationSeconds) as? Double ?? 2.2

        let initialDeepSeekKey = credentialStore.apiKey(for: .deepSeekAPIKey)
        let initialOpenAIKey = credentialStore.apiKey(for: .openAIAPIKey)
        let initialCustomKey = credentialStore.apiKey(for: .customAPIKey)

        let defaultPreset: LLMProviderPreset = (!initialOpenAIKey.isEmpty && initialDeepSeekKey.isEmpty) ? .openAI : .deepSeek
        self.llmPreset = LLMProviderPreset(rawValue: defaults.string(forKey: Keys.llmPreset) ?? "") ?? defaultPreset

        self.deepSeekBaseURL = defaults.string(forKey: Keys.deepSeekBaseURL) ?? LLMProviderPreset.deepSeek.defaultBaseURL
        self.deepSeekModel = defaults.string(forKey: Keys.deepSeekModel) ?? LLMProviderPreset.deepSeek.defaultModel
        self.openAIBaseURL = defaults.string(forKey: Keys.openAIBaseURL) ?? LLMProviderPreset.openAI.defaultBaseURL
        self.openAIModel = defaults.string(forKey: Keys.openAIModel) ?? LLMProviderPreset.openAI.defaultModel
        self.openAITranscribeModel = defaults.string(forKey: Keys.openAITranscribeModel) ?? "gpt-4o-mini-transcribe"
        self.customBaseURL = defaults.string(forKey: Keys.customBaseURL) ?? LLMProviderPreset.custom.defaultBaseURL
        self.customModel = defaults.string(forKey: Keys.customModel) ?? LLMProviderPreset.custom.defaultModel

        self.autoPolishAfterDictation = defaults.object(forKey: Keys.autoPolishAfterDictation) as? Bool ?? false
        self.customVocabulary = defaults.string(forKey: Keys.customVocabulary) ?? ""

        if let data = defaults.data(forKey: Keys.replacementRules),
           let decoded = try? JSONDecoder().decode([VoiceReplacementRule].self, from: data) {
            self.replacementRules = decoded
        } else {
            self.replacementRules = VoiceReplacementRule.defaults
        }

        if let data = defaults.data(forKey: Keys.customQuickActions),
           let decoded = try? JSONDecoder().decode([CustomQuickAction].self, from: data) {
            self.customQuickActions = decoded
        } else {
            self.customQuickActions = []
        }

        self.touchScaleMode = TouchScaleMode(rawValue: defaults.string(forKey: Keys.touchScaleMode) ?? "") ?? .comfortable
        let delay = defaults.double(forKey: Keys.orbMoveDelay)
        self.orbMoveDelay = [0.35, 0.5, 0.7].contains(delay) ? delay : 0.5
        self.orbWheel = OrbWheelConfiguration.load(from: defaults.data(forKey: Keys.orbWheel),
                                                    legacy: defaults.data(forKey: Keys.orbShortcuts))
        self.collapseAfterInject = defaults.object(forKey: Keys.collapseAfterInject) as? Bool ?? true
        self.showMiniTouchBarInPod = defaults.object(forKey: Keys.showMiniTouchBarInPod) as? Bool ?? true
        self.idleOrbOpacity = defaults.object(forKey: Keys.idleOrbOpacity) as? Double ?? 0.92

        if let data = defaults.data(forKey: Keys.snippets),
           let decoded = try? JSONDecoder().decode([QuickSnippet].self, from: data),
           !decoded.isEmpty {
            self.snippets = decoded
        } else {
            self.snippets = QuickSnippet.defaults
        }

        self.deepSeekAPIKey = initialDeepSeekKey
        self.openAIAPIKey = initialOpenAIKey
        self.customAPIKey = initialCustomKey
        self.siliconFlowAPIKey = credentialStore.apiKey(for: .siliconFlowAPIKey)
        self.groqAPIKey = credentialStore.apiKey(for: .groqAPIKey)
        self.customASRAPIKey = credentialStore.apiKey(for: .customASRAPIKey)
    }

    // MARK: - Active Resolved Cloud ASR Endpoint

    public var activeCloudASRBaseURL: String {
        switch cloudASRPreset {
        case .openAI: return openAIBaseURL
        case .siliconFlow: return siliconFlowASRBaseURL
        case .groq: return groqASRBaseURL
        case .custom: return customASRBaseURL
        }
    }

    public var activeCloudASRModel: String {
        switch cloudASRPreset {
        case .openAI: return openAITranscribeModel
        case .siliconFlow: return siliconFlowASRModel
        case .groq: return groqASRModel
        case .custom: return customASRModel
        }
    }

    public var activeCloudASRAPIKey: String {
        switch cloudASRPreset {
        case .openAI: return openAIAPIKey
        case .siliconFlow: return siliconFlowAPIKey
        case .groq: return groqAPIKey
        case .custom: return customASRAPIKey.isEmpty ? customAPIKey : customASRAPIKey
        }
    }

    // MARK: - Active Resolved LLM Endpoint

    public var activeLLMBaseURL: String {
        switch llmPreset {
        case .deepSeek: return deepSeekBaseURL
        case .openAI: return openAIBaseURL
        case .custom: return customBaseURL
        }
    }

    public var activeLLMModel: String {
        switch llmPreset {
        case .deepSeek: return deepSeekModel
        case .openAI: return openAIModel
        case .custom: return customModel
        }
    }

    public var activeLLMAPIKey: String {
        switch llmPreset {
        case .deepSeek: return deepSeekAPIKey
        case .openAI: return openAIAPIKey
        case .custom: return customAPIKey
        }
    }

    public var hasConfiguredLLMKey: Bool {
        !activeLLMAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var vocabularyTerms: [String] {
        var seen = Set<String>()
        return customVocabulary
            .components(separatedBy: CharacterSet(charactersIn: ",，;；\n\t"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func saveCodable<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private enum Keys {
        static let microphoneID = "flickhalo.microphoneID"
        static let asrBackend = "flickhalo.asrBackend"
        static let cloudASRPreset = "flickhalo.cloudASRPreset"
        static let siliconFlowASRBaseURL = "flickhalo.siliconFlowASRBaseURL"
        static let siliconFlowASRModel = "flickhalo.siliconFlowASRModel"
        static let groqASRBaseURL = "flickhalo.groqASRBaseURL"
        static let groqASRModel = "flickhalo.groqASRModel"
        static let customASRBaseURL = "flickhalo.customASRBaseURL"
        static let customASRModel = "flickhalo.customASRModel"
        static let speechLocale = "flickhalo.speechLocale"
        static let autoStopOnSilence = "flickhalo.autoStopOnSilence"
        static let silenceDurationSeconds = "flickhalo.silenceDurationSeconds"
        static let llmPreset = "flickhalo.llmPreset"
        static let deepSeekBaseURL = "flickhalo.deepSeekBaseURL"
        static let deepSeekModel = "flickhalo.deepSeekModel"
        static let openAIBaseURL = "flickhalo.openAIBaseURL"
        static let openAIModel = "flickhalo.openAIModel"
        static let openAITranscribeModel = "flickhalo.openAITranscribeModel"
        static let customBaseURL = "flickhalo.customBaseURL"
        static let customModel = "flickhalo.customModel"
        static let autoPolishAfterDictation = "flickhalo.autoPolishAfterDictation"
        static let customVocabulary = "flickhalo.customVocabulary"
        static let replacementRules = "flickhalo.replacementRules"
        static let customQuickActions = "flickhalo.customQuickActions"
        static let touchScaleMode = "flickhalo.touchScaleMode"
        static let orbMoveDelay = "flickhalo.orbMoveDelay"
        static let orbWheel = "flickhalo.orbWheel.v2"
        static let orbShortcuts = "flickhalo.orbShortcuts"
        static let collapseAfterInject = "flickhalo.collapseAfterInject"
        static let showMiniTouchBarInPod = "flickhalo.showMiniTouchBarInPod"
        static let idleOrbOpacity = "flickhalo.idleOrbOpacity"
        static let snippets = "flickhalo.snippets"
        static let savedOrbCenterX = "flickhalo.savedOrbCenterX"
        static let savedOrbCenterY = "flickhalo.savedOrbCenterY"
    }
}
