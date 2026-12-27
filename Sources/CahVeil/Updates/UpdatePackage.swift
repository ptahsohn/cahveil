import CryptoKit
import Foundation
import Security

enum UpdateFailure: Error, Equatable {
    /// The download did not finish.
    case download
    /// The file was not signed with CahVeil's release key.
    case signature
    /// Signed, but not the version that was offered, or not for this Mac.
    case contents
    /// macOS did not let CahVeil replace its own app.
    case replace
}

/// Downloads, checks and installs a release (F-19.7). Holds no state.
enum UpdatePackage {
    static let maxBytes: Int64 = 200_000_000

    // MARK: Checks (pure, unit-tested)

    /// `signature` is the text of the `.sig` file: base64 of an Ed25519 signature over the whole DMG.
    static func isSigned(_ file: Data, signature: Data, publicKey: String) -> Bool {
        guard let raw = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let text = String(data: signature, encoding: .utf8),
              let bytes = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return key.isValidSignature(bytes, for: file)
    }

    /// The signature proves who made the DMG, not which release it is. Without this, an old
    /// signed DMG could be passed off as a new one to bring back a fixed bug.
    static func isOffered(info: [String: Any], bundleIdentifier: String?, offered: AppVersion,
                          system: OperatingSystemVersion) -> Bool {
        guard let bundleIdentifier, info["CFBundleIdentifier"] as? String == bundleIdentifier,
              (info["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init) == offered else { return false }
        // An app that cannot open on this macOS would leave the Mac without protection.
        guard let minimum = info["LSMinimumSystemVersion"] as? String else { return true }
        guard let needed = AppVersion(minimum.contains(".") ? minimum : minimum + ".0") else { return false }
        return (needed.major, needed.minor, needed.patch) <= (system.majorVersion, system.minorVersion, system.patchVersion)
    }

    /// Waits up to 30 s for this copy to quit, then opens the new one.
    static func relaunchScript(pid: Int32, appPath: String) -> String {
        let quoted = "'" + appPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "i=0; while /bin/kill -0 \(pid) 2>/dev/null && [ $i -lt 150 ]; do /bin/sleep 0.2; i=$((i+1)); done; /usr/bin/open \(quoted)"
    }

    /// False for a copy that this user cannot replace: on a disk image, moved by macOS
    /// (App Translocation), or in a folder that needs an admin password.
    static func canReplace(_ app: URL) -> Bool {
        let files = FileManager.default
        return !app.path.contains("/AppTranslocation/") && files.isWritableFile(atPath: app.path)
            && files.isWritableFile(atPath: app.deletingLastPathComponent().path)
    }

    // MARK: Download

    static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.cahveil.app", isDirectory: true)
            .appendingPathComponent("Updates", isDirectory: true)
    }

    static func deleteDownloads() { try? FileManager.default.removeItem(at: folder) }

    /// Returns the DMG once its signature is proven. A file that fails is deleted, unopened.
    static func download(_ release: AppRelease, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let signature = release.signature else { throw UpdateFailure.signature }
        // A folder of its own, so a cancelled download cleaning up never touches the next one.
        let own = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let dmg = own.appendingPathComponent("CahVeil-\(release.version).dmg")
        do {
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            try await FileDownload.run(signature, to: signatureFile(of: dmg), maxBytes: 4096) { _ in }
            try await FileDownload.run(release.download, to: dmg, maxBytes: maxBytes, progress: progress)
        } catch {
            try? FileManager.default.removeItem(at: own)
            throw UpdateFailure.download
        }
        try verify(dmg)
        return dmg
    }

    private static func signatureFile(of dmg: URL) -> URL { dmg.appendingPathExtension("sig") }

    private static func verify(_ dmg: URL) throws {
        guard let file = try? Data(contentsOf: dmg), let signature = try? Data(contentsOf: signatureFile(of: dmg)),
              isSigned(file, signature: signature, publicKey: UpdateKey.publicKey) else {
            try? FileManager.default.removeItem(at: dmg.deletingLastPathComponent())
            throw UpdateFailure.signature
        }
    }

    // MARK: Install

    /// Copies the new app out of the DMG to a private folder on the same disk as `app`.
    /// Changes nothing yet. Takes a few seconds, so keep it off the main thread.
    static func stage(_ dmg: URL, version: AppVersion, replacing app: URL) throws -> URL {
        try verify(dmg) // it may have waited for days since the download
        let files = FileManager.default
        let mount = dmg.deletingLastPathComponent().appendingPathComponent("mount-\(UUID().uuidString)", isDirectory: true)
        do {
            try files.createDirectory(at: mount, withIntermediateDirectories: true)
            try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", mount.path, dmg.path)
        } catch {
            throw UpdateFailure.contents
        }
        defer { try? run("/usr/bin/hdiutil", "detach", mount.path, "-force") }

        let source = mount.appendingPathComponent("CahVeil.app", isDirectory: true)
        let plist = source.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              isOffered(info: info, bundleIdentifier: Bundle.main.bundleIdentifier, offered: version,
                        system: ProcessInfo.processInfo.operatingSystemVersion) else { throw UpdateFailure.contents }
        let staged: URL
        do {
            staged = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
                .appendingPathComponent(app.lastPathComponent, isDirectory: true)
            try files.copyItem(at: source, to: staged)
            // Its signature is proven. With the flag, macOS would run it from a temporary
            // read-only place, where it could not update itself again.
            try SelfInstaller.clearQuarantine(staged)
        } catch {
            throw UpdateFailure.replace
        }
        guard isIntact(staged) else {
            discardStaged(staged)
            throw UpdateFailure.contents
        }
        return staged
    }

    static func discardStaged(_ staged: URL) {
        try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
    }

    /// Swaps the app. If macOS refuses, the old app is still in place.
    static func replace(_ app: URL, with staged: URL) throws {
        defer { discardStaged(staged) }
        do {
            _ = try FileManager.default.replaceItemAt(app, withItemAt: staged, options: .usingNewMetadataOnly)
        } catch {
            throw UpdateFailure.replace
        }
    }

    static func openAfterQuit(_ app: URL) throws {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", relaunchScript(pid: ProcessInfo.processInfo.processIdentifier, appPath: app.path)]
        try shell.run() // keeps running after CahVeil quits
    }

    /// Every file matches the app's own code signature, so the copy is complete.
    private static func isIntact(_ app: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    private static func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice // never waits for an answer
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
    }
}

/// One file download with progress, a size limit and cancellation.
private final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let maxBytes: Int64
    private let progress: @Sendable (Double) -> Void
    // Set before the task starts, then used only on the session's own serial queue.
    private var continuation: CheckedContinuation<Void, Error>?
    private var failure: Error? = URLError(.unknown)
    private var lastPercent = -1

    private init(destination: URL, maxBytes: Int64, progress: @escaping @Sendable (Double) -> Void) {
        self.destination = destination
        self.maxBytes = maxBytes
        self.progress = progress
    }

    static func run(_ url: URL, to destination: URL, maxBytes: Int64,
                    progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        let delegate = FileDownload(destination: destination, maxBytes: maxBytes, progress: progress)
        let session = URLSession(configuration: UpdateChecker.sessionConfiguration(), delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.continuation = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= maxBytes else { return downloadTask.cancel() }
        guard totalBytesExpectedToWrite > 0 else { return }
        let done = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        guard Int(done * 100) != lastPercent else { return }
        lastPercent = Int(done * 100)
        progress(min(1, done))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { return }
        do {
            try FileManager.default.moveItem(at: location, to: destination) // `location` goes when this returns
            failure = nil
        } catch {
            failure = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error ?? failure { continuation?.resume(throwing: error) } else { continuation?.resume() }
        continuation = nil
    }
}
