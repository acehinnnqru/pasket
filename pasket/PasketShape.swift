import SwiftUI

nonisolated enum PasketShape {
    static let controlRadius: CGFloat = 8
    static let menuInset: CGFloat = 6
    static let panelRadius: CGFloat = 20
    static let buttonIconWidth: CGFloat = 14

    static var compact: RoundedRectangle {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
    }

    static var control: RoundedRectangle {
        RoundedRectangle(cornerRadius: controlRadius, style: .continuous)
    }

    static var card: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    static var menu: RoundedRectangle {
        // Keep the outer curve concentric with the inset menu items.
        RoundedRectangle(cornerRadius: controlRadius + menuInset, style: .continuous)
    }
}

extension View {
    // Keep the symbol centered at its natural size. Text and shortcuts sit outside this frame.
    func pasketButtonIcon() -> some View {
        frame(width: PasketShape.buttonIconWidth, height: 16)
    }
}
