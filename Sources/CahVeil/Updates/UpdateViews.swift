import AppKit
import SwiftUI

/// One row in the menu bar panel while a newer release is waiting. No row otherwise.
struct UpdateRow: View {
    @ObservedObject private var updates = UpdateChecker.shared
    private let accent = Color(red: 0.24, green: 0.78, blue: 0.95)

    var body: some View {
        if let release = updates.available {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("CahVeil \(release.version.description) is available").font(.caption.weight(.semibold))
                    Text(detail).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(updates.downloadOpened ? "Download Again" : "Download") { updates.openDownload() }
                    .controlSize(.small)
            }
            .padding(8)
            .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var detail: String {
        if updates.downloadOpened { return "Downloading in your browser. Then quit CahVeil below and open the disk image to install." }
        return updates.current.map { "You have \($0.description)." } ?? ""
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
            if updates.available != nil {
                Button("Download") { updates.openDownload() }
            } else {
                Button("Check Now") { Task { await updates.check(byUser: true) } }
                    .disabled(updates.status == .checking)
            }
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
            return "CahVeil \(release.version.description) is available. You have \(version)."
        }
        if updates.automatic {
            let last = updates.lastCheck.map { " Last checked \($0.formatted(date: .abbreviated, time: .shortened))." } ?? ""
            return "Looks on GitHub once a day and shows a dot when there is a new version. You have \(version).\(last)"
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
