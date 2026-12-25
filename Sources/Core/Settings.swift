import Foundation

public struct AppSettings: Codable, Equatable, Sendable {
    public var mode: Mode = .localOnly
    public var localModel: LocalModelChoice = .appleOnDevice
    public var claudeModelID = "claude-opus-5-6"
    public var holdKey: HoldKey = .rightOption
    /// Bundle IDs and site names the person adds to the built-in private list.
    public var privateApps: [String] = []
    public var privateSites: [String] = []
    /// A language code such as "en-IN". Nil follows the Mac.
    public var speechLanguage: String?
    /// Replies and questions are read aloud as well as shown.
    public var speaksReplies = true
    public init() {}
}

extension AppSettings {
    /// Settings from an older version lack what is new. That keeps its first value, and nothing else is lost.
    public init(from decoder: any Decoder) throws {
        self.init()
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, into value: inout Value) throws {
            if let new = try saved.decodeIfPresent(Value.self, forKey: key) { value = new }
        }
        try read(.mode, into: &mode)
        try read(.localModel, into: &localModel)
        try read(.claudeModelID, into: &claudeModelID)
        try read(.holdKey, into: &holdKey)
        try read(.privateApps, into: &privateApps)
        try read(.privateSites, into: &privateSites)
        try read(.speechLanguage, into: &speechLanguage)
        try read(.speaksReplies, into: &speaksReplies)
    }
}

public enum LocalModelChoice: Codable, Equatable, Hashable, Sendable {
    /// The model built into macOS. Nothing to download.
    case appleOnDevice
    /// Gemma 4 12B, which this app starts and stops by itself. Needs llama.cpp and 7.5 GB of files.
    case gemma
    /// A model served by another program on this Mac, such as llama.cpp or LM Studio.
    case server(address: URL, model: String)
}

/// The key held down while speaking.
public enum HoldKey: String, Codable, CaseIterable, Sendable {
    case rightOption, rightCommand, controlOptionSpace

    public var plainName: String {
        switch self {
        case .rightOption: "right Option (⌥)"
        case .rightCommand: "right Command (⌘)"
        case .controlOptionSpace: "Control-Option-Space (⌃⌥Space)"
        }
    }
}
