import SwiftUI

/// The symbols of the main actions. This file belongs to the iPhone app and to the Apple Watch app, so that a change
/// here changes both.
enum ActionSymbol {
    static let bolus = "syringe.fill"
    static let food = "fork.knife"
    static let profile = "person.fill"
    /// Drawn by ActionPicture: a ring with a full dot
    static let target = "target"
    static let settings = "gearshape.fill"
    static let watch = "applewatch"
}

/// The picture of a main action. The target is our own, all others are symbols of the system.
struct ActionPicture: View {
    let name: String
    /// As text of this size, or else the picture fills its frame
    var fontSize: CGFloat?

    var body: some View {
        if name == ActionSymbol.target {
            TargetShape()
                .fill(style: FillStyle(eoFill: true))
                .aspectRatio(1, contentMode: .fit)
                .frame(width: fontSize.map { $0 * 1.15 }, height: fontSize.map { $0 * 1.15 })
        } else if let fontSize {
            Image(systemName: name).font(.system(size: fontSize, weight: .semibold))
        } else {
            Image(systemName: name).resizable().scaledToFit()
        }
    }
}

/// A ring and a full dot in its middle, to be filled with the even-odd rule
struct TargetShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        var path = Path()
        for part in [0.467, 0.358, 0.213] {
            let radius = side * CGFloat(part)
            path.addEllipse(in: CGRect(x: rect.midX - radius, y: rect.midY - radius, width: 2 * radius, height: 2 * radius))
        }
        return path
    }
}

/// The deep colours of the main actions, on which white is easy to read. The same on the iPhone and on the Apple Watch.
enum ActionColor {
    static let bolus = Color(red: 0.08, green: 0.43, blue: 0.92)
    static let food = Color(red: 0.87, green: 0.63, blue: 0)
    static let profile = Color(red: 0.62, green: 0.24, blue: 0.86)
    static let target = Color(red: 0.08, green: 0.63, blue: 0.28)
    static let settings = Color(red: 0.43, green: 0.43, blue: 0.46)
}
