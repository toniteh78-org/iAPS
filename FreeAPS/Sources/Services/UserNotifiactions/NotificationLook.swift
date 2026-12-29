import SwiftUI
import UIKit
import UserNotifications

extension Notification.Name {
    /// The cannula was changed, postponed or its reminder was changed
    static let cannulaDidChange = Notification.Name("iAPS.cannulaDidChange")
    /// The carbs were postponed
    static let carbsDidPostpone = Notification.Name("iAPS.carbsDidPostpone")
}

/// The coloured picture of a notification. iOS shows a square part of it at the right side of the notification, and the
/// whole of it when the notification is held.
struct NotificationPicture {
    let kind: AlertKind
    /// Large, beside the symbol
    let title: String
    let detail: String
    /// The number is the small picture, and not the symbol
    var showsTitleAlone = false
    /// How far the ring of the cannula is filled
    var fraction: CGFloat = 1

    private static let size = CGSize(width: 1136, height: 426)

    /// iOS takes the file away, so it is written again for each notification
    func attachment() -> UNNotificationAttachment? {
        let (image, part) = draw()
        guard let data = image.pngData() else { return nil }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("notification-" + UUID().uuidString)
            .appendingPathExtension("png")
        do {
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return try UNNotificationAttachment(
                identifier: kind.rawValue,
                url: file,
                options: [UNNotificationAttachmentOptionsThumbnailClippingRectKey: part.dictionaryRepresentation]
            )
        } catch {
            debug(.service, "Notification picture: \(error.localizedDescription)")
            try? FileManager.default.removeItem(at: file)
            return nil
        }
    }

    /// The picture, and the part of it which is shown small, from 0 to 1
    func draw() -> (UIImage, CGRect) {
        let size = Self.size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        // The symbol, the gap and the text stand in the middle together
        let titleFont = UIFont.systemFont(ofSize: showsTitleAlone ? 118 : 138, weight: .bold)
        let detailFont = UIFont.systemFont(ofSize: 48, weight: .medium)
        let titleText = NSAttributedString(string: title, attributes: [
            .font: titleFont, .foregroundColor: UIColor.white, .kern: -3
        ])
        let detailText = NSAttributedString(string: detail, attributes: [.font: detailFont, .foregroundColor: UIColor.white])
        let symbolSide: CGFloat = 250
        let gap: CGFloat = 76
        let room = size.width - 80 - symbolSide - gap
        let titleWidth = min(titleText.size().width, room)
        let textWidth = max(titleWidth, min(detailText.size().width, room))
        let left = max((size.width - symbolSide - gap - textWidth) / 2, 40)
        let symbol = CGRect(x: left, y: (size.height - symbolSide) / 2, width: symbolSide, height: symbolSide)
        let textLeft = symbol.maxX + gap
        let titleMiddle: CGFloat = showsTitleAlone ? 166 : 182
        let detailMiddle: CGFloat = showsTitleAlone ? 312 : 296

        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            UIColor(kind.color).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            if let gleam = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [UIColor.white.withAlphaComponent(0.2).cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray,
                locations: [0, 1]
            ) {
                context.drawLinearGradient(gleam, start: .zero, end: CGPoint(x: 0, y: size.height / 2), options: [])
            }
            drawSymbol(in: symbol, context)
            draw(titleText, titleWidth, CGPoint(x: textLeft, y: titleMiddle))
            draw(detailText, min(detailText.size().width, room), CGPoint(x: textLeft, y: detailMiddle))
        }

        let part: CGRect
        if showsTitleAlone {
            let side: CGFloat = 232
            part = CGRect(
                x: min(max(textLeft + titleWidth / 2 - side / 2, 0), size.width - side),
                y: titleMiddle - side / 2, width: side, height: side
            )
        } else {
            part = symbol.insetBy(dx: -46, dy: -46)
        }
        return (image, CGRect(
            x: part.minX / size.width, y: part.minY / size.height,
            width: part.width / size.width, height: part.height / size.height
        ))
    }

    /// One line, narrower when it has no room
    private func draw(_ text: NSAttributedString, _ width: CGFloat, _ start: CGPoint) {
        let full = text.size()
        guard full.width > 0, let context = UIGraphicsGetCurrentContext() else { return }
        let scale = min(width / full.width, 1)
        context.saveGState()
        context.translateBy(x: start.x, y: start.y)
        context.scaleBy(x: scale, y: scale)
        text.draw(at: CGPoint(x: 0, y: -full.height / 2))
        context.restoreGState()
    }

    private func drawSymbol(in rect: CGRect, _ context: CGContext) {
        if let name = kind.systemName {
            let configuration = UIImage.SymbolConfiguration(pointSize: rect.height * 0.7, weight: .semibold)
            guard let symbol = UIImage(systemName: name, withConfiguration: configuration)?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            else { return }
            let scale = min(rect.width / symbol.size.width, rect.height / symbol.size.height, 1)
            let size = CGSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
            symbol.draw(in: CGRect(
                x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height
            ))
            return
        }

        var glyph = rect.insetBy(dx: 14, dy: 14)
        if kind == .cannula || kind == .cannulaOver {
            let line = rect.width * 0.09
            let radius = rect.width / 2 - line / 2
            let middle = CGPoint(x: rect.midX, y: rect.midY)
            context.setLineWidth(line)
            context.setLineCap(.round)
            context.setStrokeColor(UIColor.white.withAlphaComponent(0.33).cgColor)
            context.addArc(center: middle, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
            context.strokePath()
            context.setStrokeColor(UIColor.white.cgColor)
            context.addArc(
                center: middle, radius: radius, startAngle: -.pi / 2,
                endAngle: -.pi / 2 + 2 * .pi * min(max(fraction, 0.02), 1), clockwise: false
            )
            context.strokePath()
            glyph = rect.insetBy(dx: rect.width * 0.19, dy: rect.height * 0.19)
        }
        context.setFillColor(UIColor.white.cgColor)
        for part in kind.parts(in: glyph) {
            context.addPath(part.cgPath)
            context.fillPath()
        }
    }
}

/// The buttons under a notification. They also stand under it on the watch, and work without opening iAPS.
enum NotificationReply: String {
    case cannulaChanged = "FreeAPS.cannula.changed"
    case cannulaHour = "FreeAPS.cannula.hour"
    case cannulaFourHours = "FreeAPS.cannula.fourHours"
    case carbsLater = "FreeAPS.carbs.later"

    static let cannulaCategory = "FreeAPS.cannula"
    static let carbsCategory = "FreeAPS.carbs"
    static let carbsPause: TimeInterval = 15 * 60

    private var title: String {
        switch self {
        case .cannulaChanged: return NSLocalizedString("I changed it", comment: "The cannula")
        case .cannulaHour: return NSLocalizedString("Postpone 1 hour", comment: "Notification button")
        case .cannulaFourHours: return NSLocalizedString("Postpone 4 hours", comment: "Notification button")
        case .carbsLater: return NSLocalizedString("Postpone 15 min", comment: "Notification button")
        }
    }

    static var categories: Set<UNNotificationCategory> {
        func category(_ identifier: String, _ replies: [NotificationReply]) -> UNNotificationCategory {
            UNNotificationCategory(
                identifier: identifier,
                actions: replies.map { UNNotificationAction(identifier: $0.rawValue, title: $0.title, options: []) },
                intentIdentifiers: [],
                options: []
            )
        }
        return [
            category(cannulaCategory, [.cannulaChanged, .cannulaHour, .cannulaFourHours]),
            category(carbsCategory, [.carbsLater])
        ]
    }

    @MainActor func carryOut() {
        debug(.service, "Notification button: \(rawValue)")
        switch self {
        case .cannulaChanged: RptCannula.shared.changedByHand(Date())
        case .cannulaHour: RptCannula.shared.postpone(until: Date().addingTimeInterval(3600))
        case .cannulaFourHours: RptCannula.shared.postpone(until: Date().addingTimeInterval(4 * 3600))
        case .carbsLater: CarbsPause.start()
        }
    }
}

/// No notification and no strip for the needed carbs until this time
enum CarbsPause {
    private static let key = "notifications.carbsPausedUntil"

    static func start() {
        UserDefaults.standard.set(Date().addingTimeInterval(NotificationReply.carbsPause), forKey: key)
        Foundation.NotificationCenter.default.post(name: .carbsDidPostpone, object: nil)
    }

    static var isOn: Bool {
        guard let end = UserDefaults.standard.object(forKey: key) as? Date else { return false }
        // Not longer than it can be, also after the clock of the phone was set back
        return end > Date() && end.timeIntervalSinceNow <= NotificationReply.carbsPause
    }
}
