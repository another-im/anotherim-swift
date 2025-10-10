import Foundation

final actor AnotherFileManager {
    private let fileManager: FileManager
    
    let cachesDirectoryURL: URL
    
    init?() {
        let fileManager = FileManager.default
        guard let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        self.fileManager = fileManager
        self.cachesDirectoryURL = caches
    }
    
    func directoryForUser(withJid jid: String) throws -> URL {
        let userDirectory = cachesDirectoryURL.appending(path: jid)
        
        let exists = fileManager.fileExists(atPath: userDirectory.absoluteString)
        if exists {
            return userDirectory
        } else {
            try fileManager.createDirectory(at: userDirectory, withIntermediateDirectories: true)
            return userDirectory
        }
    }
    
    func removeItem(at url: URL) throws {
        try fileManager.removeItem(at: url)
    }
}
