import Foundation

public final class UserProfileStore: @unchecked Sendable {
    public static let shared = UserProfileStore()
    
    private let fileManager = FileManager.default
    private let profileFileName = "user_vocal_profile.json"
    
    public var currentProfile: UserVocalProfile
    
    public init() {
        self.currentProfile = UserVocalProfile.defaultProfile()
        loadProfile()
    }
    
    private var profileURL: URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("PitchLab", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(profileFileName)
    }
    
    public func loadProfile() {
        guard fileManager.fileExists(atPath: profileURL.path) else { return }
        do {
            let data = try Data(contentsOf: profileURL)
            let decoder = JSONDecoder()
            self.currentProfile = try decoder.decode(UserVocalProfile.self, from: data)
        } catch {
            print("Failed to load user profile: \(error)")
        }
    }
    
    public func saveProfile(_ profile: UserVocalProfile) {
        self.currentProfile = profile
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(profile)
            try data.write(to: profileURL)
        } catch {
            print("Failed to save user profile: \(error)")
        }
    }
}
