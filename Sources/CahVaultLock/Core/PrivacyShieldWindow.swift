import AppKit
import SwiftUI

final class PrivacyShieldWindow: NSPanel {
    init(frame: CGRect, mode: PrivacyMode) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        contentView = NSHostingView(rootView: PrivacyShieldView(mode: mode))
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct PrivacyShieldView: View {
    let mode: PrivacyMode
    var body: some View {
        Group {
            switch mode {
            case .minimal:
                Color.clear
            case .balanced:
                Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.22))
            case .maximum:
                Color(red: 0.035, green: 0.045, blue: 0.07).opacity(0.97)
            }
        }
        .ignoresSafeArea()
    }
}
