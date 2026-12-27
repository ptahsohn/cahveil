import AppKit
import Combine
import SwiftUI

/// Draws `RidgeField` as an image, with the version number set in the rounded system font.
final class RidgeArt {
    static let pixelSize = (width: 780, height: 408)
    private let field: RidgeField

    init(version: AppVersion, onLight: Bool) {
        let (w, h) = Self.pixelSize
        field = RidgeField(version: version, width: w, height: h,
                           mask: Self.mask(version.description, width: w, height: h), onLight: onLight)
    }

    func image(progress: Double) -> CGImage? {
        let data = Data(field.pixels(progress: Float(progress)))
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: field.width, height: field.height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: field.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// White number on black, one byte per pixel, scaled to fit whatever its length.
    private static func mask(_ text: String, width: Int, height: Int) -> [Float] {
        var bytes = [UInt8](repeating: 0, count: width * height)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            func line(_ size: CGFloat) -> NSAttributedString {
                let system = NSFont.systemFont(ofSize: size, weight: .heavy)
                let font = system.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? system
                return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
            }
            let trial = line(246).size()
            let fitted = line(min(246, 246 * CGFloat(width) * 0.86 / max(trial.width, 1)))
            let size = fitted.size()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            fitted.draw(at: NSPoint(x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2))
            NSGraphicsContext.restoreGraphicsState()
        }
        return bytes.map { Float($0) / 255 }
    }
}

/// Shown once after an update (F-19.5): the new version and a link to its release notes.
struct WhatsNewView: View {
    let version: AppVersion
    let previous: AppVersion?
    let onClose: () -> Void
    @State private var art: RidgeArt?
    @State private var finished: CGImage?
    @State private var start: Date?
    @State private var guardOn = InputGuard.isPermitted
    @FocusState private var gotItFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    private var isLight: Bool { colorScheme == .light }
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private static let sweep: TimeInterval = 1.5

    var body: some View {
        VStack(spacing: 0) {
            artwork
                .frame(width: 520, height: 272)
                .accessibilityElement()
                .accessibilityLabel("The number \(version.description) in the ridges of a fingerprint")
                .overlay(alignment: .topTrailing) { closeButton.padding(12) }
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("You're on \(version.description)")
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                    if let previous {
                        HStack(spacing: 12) {
                            Text(previous.description).foregroundStyle(ink.opacity(0.6))
                            Image(systemName: "arrow.right").font(.system(size: 12)).foregroundStyle(ink.opacity(0.6))
                            Text(version.description)
                        }
                        .font(.system(size: 16, design: .monospaced))
                        .accessibilityElement()
                        .accessibilityLabel("Updated from \(previous.description) to \(version.description)")
                    }
                }
                if !guardOn { guardRow }
                HStack {
                    Button("What's new") { NSWorkspace.shared.open(AppRelease.page) }
                        .buttonStyle(.plain)
                        .font(.system(size: 15, weight: .medium))
                        .help("Open CahVeil's releases on GitHub")
                    Spacer()
                    Button(action: onClose) {
                        Text("Got it").font(.system(size: 15, weight: .medium))
                            .foregroundStyle(isLight ? .white : Color(white: 0.08))
                            .padding(.horizontal, 22).frame(height: 44)
                            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color(white: isLight ? 0.13 : 0.9)))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                    .focused($gotItFocused)
                }
            }
            .padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 24)
        }
        .frame(width: 520)
        .foregroundStyle(ink)
        .background(isLight ? .white : Color(red: 0.09, green: 0.09, blue: 0.1))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        // Otherwise the keyboard starts on Set Up… or What's new, and Space would press that.
        // The window picks its first control when it becomes key, so choose after that;
        // `defaultFocus` had no effect here.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            DispatchQueue.main.async { gotItFocused = true }
        }
        .onReceive(timer) { _ in guardOn = InputGuard.isPermitted }
        .task(id: colorScheme) { await draw() } // again if the Mac changes mode while it is open
    }

    private var ink: Color { isLight ? Color(white: 0.1) : .white }

    @ViewBuilder
    private var artwork: some View {
        if let finished {
            Image(decorative: finished, scale: 1.5).resizable()
        } else if let art, let start {
            TimelineView(.animation) { context in
                let t = min(1, max(0, context.date.timeIntervalSince(start) / Self.sweep))
                if let image = art.image(progress: 1 - pow(1 - t, 2.2)) {
                    Image(decorative: image, scale: 1.5).resizable()
                }
            }
        } else {
            Color(white: isLight ? 0.965 : 0.055)
        }
    }

    private func draw() async {
        let art = RidgeArt(version: version, onLight: isLight)
        if !reduceMotion, finished == nil {
            self.art = art
            start = Date()
            try? await Task.sleep(nanoseconds: UInt64(Self.sweep * 1_000_000_000))
            guard !Task.isCancelled else { return }
        }
        finished = art.image(progress: 1)
        self.art = nil
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ink.opacity(0.8))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color(white: isLight ? 0.88 : 0.14)))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("Close")
    }

    /// Builds are ad-hoc signed, so macOS takes each version for a new app and drops the
    /// permission. Say so here, or the guard stays off until someone notices.
    private var guardRow: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Turn the keyboard guard on")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(isLight ? Color(red: 0.5, green: 0.28, blue: 0) : Color(red: 1, green: 0.82, blue: 0.54))
                Text("macOS asks for this permission again after an update. If CahVeil is already in the list, remove it and add it again. Your apps are still locked and hidden.")
                    .font(.system(size: 12)).foregroundStyle(ink.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Set Up…") { InputGuard.requestPermission() }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isLight ? Color(red: 1, green: 0.94, blue: 0.85) : Color(red: 0.21, green: 0.15, blue: 0.1)))
    }
}

private final class WhatsNewWindow: NSWindow {
    override var canBecomeKey: Bool { true } // borderless windows refuse by default
}

@MainActor
final class WhatsNewWindowController {
    static let shared = WhatsNewWindowController()
    static let lastRunVersionKey = "cahveil.lastRunVersion"
    private var window: NSWindow?

    /// Call at launch, before the welcome window marks itself as shown. `isLockCardUp`
    /// is asked again until it is false, so this never competes with an unlock.
    func showIfUpdated(isExistingUser: Bool, defaults: UserDefaults = .standard,
                       current: AppVersion? = .current, isLockCardUp: @escaping () -> Bool) {
        guard let current else { return }
        let lastRun = defaults.string(forKey: Self.lastRunVersionKey).flatMap(AppVersion.init)
        switch UpdateRules.whatsNew(current: current, lastRun: lastRun, isExistingUser: isExistingUser) {
        case .none:
            defaults.set(current.description, forKey: Self.lastRunVersionKey)
        case .show(let previous):
            presentWhenClear(current, previous, defaults, isLockCardUp)
        }
    }

    private func presentWhenClear(_ version: AppVersion, _ previous: AppVersion?, _ defaults: UserDefaults,
                                  _ isLockCardUp: @escaping () -> Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            if isLockCardUp() { return self.presentWhenClear(version, previous, defaults, isLockCardUp) }
            // Recorded only now: if CahVeil quits before this, the next launch shows it.
            defaults.set(version.description, forKey: Self.lastRunVersionKey)
            self.present(version, previous)
        }
    }

    private func present(_ version: AppVersion, _ previous: AppVersion?) {
        let view = WhatsNewView(version: version, previous: previous) { [weak self] in
            self?.window?.close()
            self?.window = nil
        }
        let created = WhatsNewWindow(contentViewController: NSHostingController(rootView: view))
        created.styleMask = [.borderless]
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.level = .floating // under the lock card and its covers
        created.isMovableByWindowBackground = true
        created.isReleasedWhenClosed = false
        created.title = "What's New in CahVeil"
        created.center()
        window = created
        NSApp.activate(ignoringOtherApps: true)
        created.makeKeyAndOrderFront(nil)
    }
}
