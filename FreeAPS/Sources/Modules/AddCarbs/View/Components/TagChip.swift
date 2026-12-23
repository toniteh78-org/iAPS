import Foundation
import SwiftUI

struct TagChip: View {
    let tag: String
    let isSelected: Bool
    let onTap: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var isFavorites: Bool {
        tag == FoodTags.favorites
    }

    private var tagColor: Color { .orange }

    var body: some View {
        Button(action: onTap) {
            Group {
                if isFavorites {
                    // Use SF Symbol for favorites - filled when selected, outline when not
                    Image(systemName: isSelected ? "star.fill" : "star")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(isSelected ? .white : tagColor)
                } else {
                    // Regular text tag
                    Text(tag)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(isSelected ? .white : colorScheme == .dark ? .white : .primary)
                }
            }
            .opacity(isSelected ? 1.0 : 0.85)
            .padding(.horizontal, 14)
            .frame(minHeight: 33)
            .glassCapsule(tint: isSelected ? .orange : nil, strength: 0.88)
        }
        .buttonStyle(.plain)
    }
}
