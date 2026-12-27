import SwiftUI
import UIKit

/// The symbols of the main actions. This file belongs to the iPhone app and to the Apple Watch app, so that a change
/// here changes both.
enum ActionSymbol {
    static let bolus = "syringe.fill"
    static let food = "fork.knife"
    static let profile = "person.fill"
    static let target = existing("smallcircle.filled.circle.fill", or: "target")
    static let settings = "gearshape.fill"
    static let watch = "applewatch"

    /// A symbol which the system does not know would leave an empty place
    private static func existing(_ name: String, or other: String) -> String {
        UIImage(systemName: name) == nil ? other : name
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
