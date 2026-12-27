/// The public half of the key that signs CahVeil releases (F-19.7), in base64. The private
/// half stays on the release Mac. Written by `scripts/update-key.swift create`. While this
/// is empty, CahVeil does not install updates itself: Download opens the browser.
enum UpdateKey {
    static let publicKey = "H/Z06TWMz+g47bkmfwq6kJQn/6Oap9TLtYNBrjIGONo="
}
