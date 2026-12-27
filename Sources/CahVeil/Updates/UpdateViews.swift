import AppKit
import SwiftUI

/// One row in the menu bar panel while a newer release is waiting. No row otherwise.
struct UpdateRow: View {
    @ObservedObject private var updates = UpdateChecker.shared
    let onRestart: () -> Void
    private let accent = Color(red: 0.24, green: 0.78, blue: 0.95)

    var body: some View {
        if let release = updates.available {
            let version = release.version.description
            switch updates.package {
            case .none:
                row("CahVeil \(version) is available", available) {
                    Button(updates.downloadOpened ? "Download Again" : "Download") { updates.download() }
                }
            case .downloading(let done):
                row("Downloading \(version)", "Protection stays on.", progress: done) {
                    Button("Cancel") { updates.cancelDownload() }
                }
            case .ready:
                row("\(version) is ready", "Restarting needs Touch ID or your password.") {
                    Button("Restart", action: onRestart)
                }
            case .installing:
                row("Installing \(version)", "CahVeil will restart in a moment.") {
                    ProgressView().controlSize(.small)
                }
            case .failed(let failure):
                row("The update was not installed", explain(failure), tint: .red) {
                    Button(failure == .replace ? "Open GitHub" : "Try Again") { updates.download() }
                }
            }
        }
    }

    private func row<Action: View>(_ title: String, _ detail: String, progress: Double? = nil, tint: Color? = nil,
                                   @ViewBuilder action: () -> Action) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption.weight(.semibold))
                    Text(detail).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                action().controlSize(.small)
            }
            if let progress { ProgressView(value: progress).controlSize(.small) }
        }
        .padding(8)
        .background((tint ?? accent).opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
    }

    private var have: String { updates.current.map { "You still have \($0.description)." } ?? "" }

    private var available: String {
        if updates.downloadOpened { return "Downloading in your browser. Then quit CahVeil below and open the disk image to install." }
        return updates.current.map { "You have \($0.description)." } ?? ""
    }

    private func explain(_ failure: UpdateFailure) -> String {
        switch failure {
        case .download: "The download did not finish. Check your connection. \(have)"
        case .signature: "The download did not match CahVeil's signature, so it was deleted. \(have)"
        case .contents: "The download was not the version offered, or does not run on this Mac, so it was deleted. \(have)"
        case .replace: "macOS did not let CahVeil replace itself. Install it from GitHub instead. \(have)"
        }
    }
}

/// The Updates part of Settings. Needs no Touch ID: it changes no lock.
struct UpdateSettingsView: View {
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Automatic updates", isOn: Binding(get: { updates.automatic }, set: { updates.setAutomatic($0) }))
                    .toggleStyle(.switch).controlSize(.small)
                Text(explanation).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if updates.available != nil, canDownload {
                Button("Download") { updates.download() }
            } else {
                Button("Check Now") { Task { await updates.check(byUser: true) } }
                    .disabled(updates.status == .checking || updates.package == .installing)
            }
        }
    }

    private var canDownload: Bool {
        switch updates.package {
        case .none, .failed: true
        case .downloading, .ready, .installing: false
        }
    }

    private var explanation: String {
        let version = updates.current?.description ?? "this version"
        switch updates.status {
        case .checking: return "Checking GitHub…"
        case .failed: return "Could not reach GitHub. Check your connection and try again."
        case .idle, .upToDate: break
        }
        if let release = updates.available {
            let state: String
            switch updates.package {
            case .none, .failed: state = "available"
            case .downloading: state = "downloading"
            case .ready: state = "ready: open the shield in the menu bar and press Restart"
            case .installing: state = "installing"
            }
            return "CahVeil \(release.version.description) is \(state). You have \(version)."
        }
        if updates.automatic {
            let last = updates.lastCheck.map { " Last checked \($0.formatted(date: .abbreviated, time: .shortened))." } ?? ""
            return "Looks on GitHub once a day, downloads quietly and waits for you to restart. You have \(version).\(last)"
        }
        return (updates.status == .upToDate ? "\(version) is the latest version. " : "You stay on \(version). ")
            + "CahVeil contacts GitHub only when you press Check Now."
    }
}

/// The dot on the menu bar shield. Never takes the click meant for the icon.
final class UpdateDotView: NSView {
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 7, height: 7))
        wantsLayer = true
        layer?.cornerRadius = 3.5
        layer?.backgroundColor = NSColor(red: 0.24, green: 0.78, blue: 0.95, alpha: 1).cgColor
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
