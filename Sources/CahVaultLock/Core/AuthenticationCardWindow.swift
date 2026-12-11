import AppKit
import SwiftUI

final class AuthenticationCardWindow: NSPanel {
    init(appName: String, targetFrame: CGRect, onAuthenticate: @escaping () -> Void) {
        let size = CGSize(width: 390, height: 270)
        let frame = CGRect(x: targetFrame.midX - size.width / 2, y: targetFrame.midY - size.height / 2, width: size.width, height: size.height)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        contentView = NSHostingView(rootView: AuthenticationCardView(appName: appName, onAuthenticate: onAuthenticate))
        orderFrontRegardless()
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct AuthenticationCardView: View {
    let appName: String
    let onAuthenticate: () -> Void
    @State private var authenticating = false
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 34, weight: .medium))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.cyan, .white.opacity(0.8))
            Text("CahVaultLock").font(.system(size: 22, weight: .semibold, design: .rounded))
            Text("\(appName) is protected").font(.system(size: 13)).foregroundStyle(.secondary)
            Button(action: onAuthenticate) {
                Label("Unlock with Touch ID or Password", systemImage: "touchid")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent).tint(.cyan).disabled(authenticating)
            Text("Your privacy is protected on this device.")
                .font(.system(size: 10)).foregroundStyle(.tertiary)
        }
        .padding(24)
        .frame(width: 390, height: 270)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.14), lineWidth: 1))
    }
}
