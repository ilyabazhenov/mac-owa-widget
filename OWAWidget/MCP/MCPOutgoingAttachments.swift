import Combine
import Foundation
import UniformTypeIdentifiers

/// A file an assistant asked to attach in prepare_mail: the bytes that will be uploaded, and
/// what the confirmation panel says about them.
struct MCPOutgoingAttachment: Sendable, Equatable, Identifiable {
    enum Origin: Sendable, Equatable {
        /// A file on the Mac; `folder` as the panel shows it (`~/Documents/Reports`).
        case disk(path: String, folder: String)
        /// An attachment of an email the assistant read.
        case mail(subject: String, from: String)
        /// A file of a meeting.
        case meeting(title: String)
        /// Named by an answer whose source is no longer known.
        case mailbox
    }

    enum Warning: Sendable, Equatable {
        /// An app, a script or an installer.
        case program
        /// The name says one kind of file, the first bytes another.
        case typeMismatch
    }

    let file: MailOutgoingFile
    let origin: Origin
    let warnings: [Warning]

    var id: UUID { file.id }

    var isFromDisk: Bool {
        if case .disk = origin { return true }
        return false
    }

    init(file: MailOutgoingFile, origin: Origin) {
        self.file = file
        self.origin = origin
        var warnings: [Warning] = []
        if MCPFileSignature.isProgram(name: file.name, data: file.data) { warnings.append(.program) }
        if MCPFileSignature.contentContradictsName(file.name, data: file.data) { warnings.append(.typeMismatch) }
        self.warnings = warnings
    }
}

/// Where an assistant may take a file from on the Mac (`attachments` with a `path`).
///
/// A second line of defence, not a boundary: a client with a shell can copy any file into
/// ~/Documents first. The panel, which shows each file and opens it, is what protects the user.
enum MCPAttachmentPathPolicy {
    enum Refusal: Error, Equatable {
        case notAbsolute
        case outsideHome
        case hidden(String)
        case library
        case notRegularFile
        case missing
        case tooLarge(Int)
    }

    /// Folders of `~/Library` files may come from: cloud drives (`CloudStorage`: Google Drive,
    /// OneDrive, Dropbox) and iCloud Drive. Lowercased, as the check compares them.
    static let allowedLibraryFolders: [[String]] = [
        ["cloudstorage"],
        ["mobile documents", "com~apple~clouddocs"],
    ]

    /// The file `raw` names, every link resolved, if an assistant may attach it. Checked on the
    /// resolved path and without regard to case (APFS ignores it): `O_NOFOLLOW` guards only the
    /// last component, and `~/Documents/x -> ~/.ssh` must not pass.
    ///
    /// Blocking: `realpath` and `lstat` of a file in Documents, Desktop or Downloads wait for the
    /// user to answer macOS's privacy question. Call it through `load`, never on the main thread.
    static func resolve(_ raw: String, home: URL) throws -> URL {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "~" || text.hasPrefix("~/") { text = home.path + text.dropFirst() }
        guard text.hasPrefix("/") else { throw Refusal.notAbsolute }
        let resolved: String
        switch realPathOrError(text) {
        case .success(let path): resolved = path
        case .failure(let code) where code == EPERM || code == EACCES: throw ReadFailure.notPermitted
        case .failure: throw Refusal.missing
        }
        let homePath = (realPath(home.path) ?? home.path).lowercased()
        let lower = resolved.lowercased()
        guard lower.hasPrefix(homePath + "/") else { throw Refusal.outsideHome }
        let inside = resolved.dropFirst(homePath.count + 1).split(separator: "/").map(String.init)
        if let hidden = inside.first(where: { $0.hasPrefix(".") }) { throw Refusal.hidden(hidden) }
        if inside.first?.lowercased() == "library" {
            let below = inside.dropFirst().map { $0.lowercased() }
            guard allowedLibraryFolders.contains(where: { below.starts(with: $0) && below.count > $0.count }) else {
                throw Refusal.library
            }
        }
        var info = stat()
        guard lstat(resolved, &info) == 0 else {
            if errno == EPERM || errno == EACCES { throw ReadFailure.notPermitted }
            throw Refusal.missing
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw Refusal.notRegularFile }
        guard Int(info.st_size) <= MailOutgoing.maxFileBytes else { throw Refusal.tooLarge(Int(info.st_size)) }
        return URL(fileURLWithPath: resolved)
    }

    static func realPath(_ path: String) -> String? {
        try? realPathOrError(path).get()
    }

    private static func realPathOrError(_ path: String) -> Result<String, Int32Error> {
        guard let pointer = realpath(path, nil) else { return .failure(Int32Error(errno)) }
        defer { free(pointer) }
        return .success(String(cString: pointer))
    }

    /// `errno` as an `Error`, compared with `EPERM` and the like by `==`.
    struct Int32Error: Error, Equatable {
        let value: Int32
        init(_ value: Int32) { self.value = value }
        static func == (lhs: Int32Error, rhs: Int32) -> Bool { lhs.value == rhs }
    }

    /// Checks and reads the file `raw` names off the main thread, both within `timeout`.
    static func load(_ raw: String, home: URL, timeout: Duration = .seconds(10)) async throws -> (url: URL, data: Data) {
        try await withDeadline(timeout) {
            let url = try resolve(raw, home: home)
            return (url, try readNow(url))
        }
    }

    /// `~/Documents/Reports` for the panel.
    static func displayFolder(of url: URL, home: URL) -> String {
        let folder = url.deletingLastPathComponent().path
        let homePath = realPath(home.path) ?? home.path
        if folder.lowercased() == homePath.lowercased() { return "~" }
        if folder.lowercased().hasPrefix(homePath.lowercased() + "/") { return "~" + folder.dropFirst(homePath.count) }
        return folder
    }

    enum ReadFailure: Error, Equatable {
        /// macOS privacy protection refused (`EPERM`): Documents, Desktop or Downloads not allowed.
        case notPermitted
        /// Nobody answered the privacy question in time, or the disk is slow.
        case timedOut
        case unreadable(String)
    }

    /// Reads the file once, off the main thread, within `timeout`.
    static func read(_ url: URL, timeout: Duration = .seconds(10)) async throws -> Data {
        try await withDeadline(timeout) { try readNow(url) }
    }

    /// Blocking: opening a file in ~/Documents waits for macOS's privacy question.
    private static func readNow(_ url: URL) throws -> Data {
        do {
            return try Data(contentsOf: url, options: .mappedIfSafe)
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            throw ReadFailure.notPermitted
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && (error.code == Int(EPERM) || error.code == Int(EACCES)) {
            throw ReadFailure.notPermitted
        } catch {
            throw ReadFailure.unreadable(error.localizedDescription)
        }
    }

    /// Runs blocking file work on a dispatch queue; past `timeout` gives up with `.timedOut`, and at
    /// once when the caller is cancelled. The work itself finishes in the background and its result
    /// is dropped. Not a task group: a group waits for its children, so it would return only when
    /// the blocking work does.
    static func withDeadline<T: Sendable>(_ timeout: Duration, _ work: @escaping @Sendable () throws -> T) async throws -> T {
        let result = FirstResult<T>()
        let timer = Task {
            try await Task.sleep(for: timeout)
            result.finish(.failure(ReadFailure.timedOut))
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                result.wait(continuation)
                DispatchQueue.global(qos: .userInitiated).async {
                    result.finish(Result { try work() })
                }
            }
        } onCancel: {
            result.finish(.failure(CancellationError()))
        }
    }

    /// Resumes a continuation with whichever result comes first, even one that came before it.
    private final class FirstResult<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<T, any Error>?
        private var continuation: CheckedContinuation<T, any Error>?

        func wait(_ continuation: CheckedContinuation<T, any Error>) {
            let ready: Result<T, any Error>? = lock.withLock {
                if result == nil { self.continuation = continuation }
                return result
            }
            if let ready { continuation.resume(with: ready) }
        }

        func finish(_ value: Result<T, any Error>) {
            let waiting: CheckedContinuation<T, any Error>? = lock.withLock {
                guard result == nil else { return nil }
                result = value
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(with: value)
        }
    }
}

/// What a file's first bytes say it is, against its name.
enum MCPFileSignature {
    /// Apps, scripts and installers: "This is a program" in the panel.
    static let programExtensions: Set<String> = [
        "app", "command", "sh", "bash", "zsh", "csh", "pkg", "mpkg", "dmg", "exe", "msi", "bat", "cmd", "com", "scr",
        "js", "jse", "vbs", "vbe", "wsf", "ps1", "scpt", "applescript", "workflow", "jar", "py", "rb", "pl", "dylib", "so",
    ]

    static func isProgram(name: String, data: Data) -> Bool {
        if programExtensions.contains((name as NSString).pathExtension.lowercased()) { return true }
        return kind(of: data) == .machO || kind(of: data) == .script
    }

    enum Kind: Equatable {
        case pdf, zip, png, jpeg, gif, machO, script, ole
    }

    static func kind(of data: Data) -> Kind? {
        let head = [UInt8](data.prefix(8))
        func starts(_ bytes: [UInt8]) -> Bool { head.count >= bytes.count && Array(head.prefix(bytes.count)) == bytes }
        if starts([0x25, 0x50, 0x44, 0x46]) { return .pdf }
        if starts([0x50, 0x4B, 0x03, 0x04]) { return .zip }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return .png }
        if starts([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if starts([0x47, 0x49, 0x46, 0x38]) { return .gif }
        if starts([0xD0, 0xCF, 0x11, 0xE0]) { return .ole }
        if starts([0x23, 0x21]) { return .script }
        if starts([0xCF, 0xFA, 0xED, 0xFE]) || starts([0xCE, 0xFA, 0xED, 0xFE]) || starts([0xCA, 0xFE, 0xBA, 0xBE]) { return .machO }
        return nil
    }

    /// What each known content may be named.
    private static let allowedExtensions: [Kind: Set<String>] = [
        .pdf: ["pdf", "ai"],
        .zip: ["zip", "docx", "xlsx", "pptx", "docm", "xlsm", "pptm", "odt", "ods", "odp", "key", "pages", "numbers", "epub", "jar", "apk", "ipa", "vsdx", "xps", "sketch", "kmz"],
        .png: ["png"],
        .jpeg: ["jpg", "jpeg", "jpe", "jfif"],
        .gif: ["gif"],
        .ole: ["doc", "xls", "ppt", "msg", "vsd", "pub", "msi"],
    ]

    /// The name promises a document or a picture and the bytes are something else: a program
    /// named `report.pdf`, or a PDF named `.docx`. Unknown contents and unknown names pass.
    static func contentContradictsName(_ name: String, data: Data) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, let kind = kind(of: data) else { return false }
        if kind == .machO || kind == .script { return !programExtensions.contains(ext) && !["", "bin", "txt"].contains(ext) }
        if let allowed = allowedExtensions[kind], allowed.contains(ext) { return false }
        // A name that claims one of the known kinds, with other bytes inside.
        return allowedExtensions.values.contains { $0.contains(ext) }
    }
}

/// Only this approval owns the editable list. Forwarded files belong to Exchange's
/// draft and cannot be removed by editing the list of pending uploads.
@MainActor
final class MCPAttachmentSelection: ObservableObject, Equatable {
    nonisolated static func == (lhs: MCPAttachmentSelection, rhs: MCPAttachmentSelection) -> Bool { lhs === rhs }

    @Published private(set) var files: [MCPOutgoingAttachment]
    @Published private(set) var busy = false
    @Published private(set) var failed = false
    private let load: ((String) async throws -> MCPOutgoingAttachment)?
    var canAdd: Bool { load != nil && files.count < MCPMailTools.maxOutgoingAttachments }

    init(_ files: [MCPOutgoingAttachment], load: ((String) async throws -> MCPOutgoingAttachment)? = nil) {
        self.files = files
        self.load = load
    }

    func remove(_ id: UUID) {
        guard !busy else { return }
        files.removeAll { $0.id == id }
        failed = false
    }

    func add(_ urls: [URL]) async {
        guard !busy, let load, !urls.isEmpty else { return }
        busy = true
        defer { busy = false }
        failed = true
        guard urls.count + files.count <= MCPMailTools.maxOutgoingAttachments else { return }
        var pending = files
        var total = pending.reduce(0) { $0 + $1.file.data.count }
        for url in urls {
            guard !Task.isCancelled, url.isFileURL,
                  let item = try? await load(url.path), item.isFromDisk,
                  !pending.contains(where: { $0.origin == item.origin }),
                  item.file.data.count <= MailOutgoing.maxFileBytes else { return }
            total += item.file.data.count
            guard total <= MailOutgoing.maxAttachmentBytes else { return }
            pending.append(item)
        }
        guard !Task.isCancelled else { return }
        files = pending
        failed = false
    }
}
