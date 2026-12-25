import AVFoundation
import Speech

public enum SpeechStatus: Sendable { case ready, needsDownload, notSupported }

public enum MicrophoneStatus: Sendable { case allowed, notAsked, denied }

/// What has to be in place before the app can listen. Only `download` and `requestMicrophone` change anything.
public enum SpeechSetup {
    public static func status(language: String?) async -> SpeechStatus {
        guard let locale = try? await locale(for: language) else { return .notSupported }
        return await isInstalled(locale) ? .ready : .needsDownload
    }

    /// Gets the language from Apple. Does nothing if it is already on this Mac.
    public static func download(language: String?) async throws {
        let locale = try await locale(for: language)
        guard await !isInstalled(locale) else { return }
        do {
            let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
            try await AssetInventory.assetInstallationRequest(supporting: [transcriber])?.downloadAndInstall()
        } catch {
            throw SpeechError.downloadFailed(name(of: locale))
        }
    }

    public static var microphone: MicrophoneStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    /// Shows the macOS question the first time. The app's Info.plist must have NSMicrophoneUsageDescription.
    public static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    static func locale(for language: String?) async throws -> Locale {
        let wanted = language.map(Locale.init(identifier:)) ?? .current
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else {
            throw SpeechError.languageNotSupported(name(of: wanted))
        }
        return locale
    }

    /// `AssetInventory.status` says "not installed" for a language that another app or macOS itself brought in, though it works.
    static func isInstalled(_ locale: Locale) async -> Bool {
        await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
    }

    static func name(of locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }
}

public enum SpeechError: Error, Equatable, Sendable, LocalizedError {
    case microphoneNotAllowed
    case noMicrophone
    case microphoneFailed(OSStatus)
    case languageNotSupported(String)
    case languageNotDownloaded(String)
    case downloadFailed(String)
    case recognitionFailed

    public var errorDescription: String? {
        switch self {
        case .microphoneNotAllowed:
            "The app isn't allowed to use the microphone. Set it up in the app's settings."
        case .noMicrophone:
            "No microphone was found. Connect one and try again."
        case .microphoneFailed(let code):
            "The microphone did not turn on (error \(code)). Check it in System Settings > Sound and try again."
        case .languageNotSupported(let name):
            "This Mac can't turn \(name) speech into text. Choose another language in the app's settings."
        case .languageNotDownloaded(let name):
            "\(name) speech is not on this Mac yet. Set up speech recognition in the app's settings."
        case .downloadFailed(let name):
            "\(name) speech could not be downloaded. Check the internet connection and try again."
        case .recognitionFailed:
            "Speech recognition stopped working. Try again."
        }
    }
}
