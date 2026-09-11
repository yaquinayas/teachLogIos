import SwiftUI

public enum TeachLogColors {
    public static let lightPrimary = Color(red: 0x66/255.0, green: 0x50/255.0, blue: 0xA4/255.0)
    public static let lightPrimaryContainer = Color(red: 0xEA/255.0, green: 0xDD/255.0, blue: 0xFF/255.0)
    public static let lightSecondary = Color(red: 0x62/255.0, green: 0x5B/255.0, blue: 0x71/255.0)
    public static let lightTertiary = Color(red: 0x7D/255.0, green: 0x52/255.0, blue: 0x60/255.0)
    public static let lightBackground = Color(red: 0xFF/255.0, green: 0xFB/255.0, blue: 0xFE/255.0)
    public static let lightText = Color(red: 0x1C/255.0, green: 0x1B/255.0, blue: 0x1F/255.0)
    public static let lightError = Color(red: 0xB3/255.0, green: 0x26/255.0, blue: 0x1E/255.0)

    public static let darkPrimary = Color(red: 0xD0/255.0, green: 0xBC/255.0, blue: 0xFF/255.0)
    public static let darkPrimaryContainer = Color(red: 0x4F/255.0, green: 0x37/255.0, blue: 0x8B/255.0)
    public static let darkSecondary = Color(red: 0xCC/255.0, green: 0xC2/255.0, blue: 0xDC/255.0)
    public static let darkTertiary = Color(red: 0xEF/255.0, green: 0xB8/255.0, blue: 0xC8/255.0)
    public static let darkBackground = Color(red: 0x1C/255.0, green: 0x1B/255.0, blue: 0x1F/255.0)
    public static let darkText = Color(red: 0xE6/255.0, green: 0xE1/255.0, blue: 0xE5/255.0)
    public static let darkError = Color(red: 0xF2/255.0, green: 0xB8/255.0, blue: 0xB5/255.0)

    public static func screenBackground(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0x27/255.0, green: 0x24/255.0, blue: 0x2C/255.0)
            : lightBackground
    }

    public static func confirmationForeground(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0x8D/255.0, green: 0xE1/255.0, blue: 0xD5/255.0)
            : Color(red: 0x00/255.0, green: 0x63/255.0, blue: 0x59/255.0)
    }

    public static func confirmationBackground(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0x1D/255.0, green: 0x45/255.0, blue: 0x40/255.0)
            : Color(red: 0xD1/255.0, green: 0xF5/255.0, blue: 0xEF/255.0)
    }
}

struct ConfirmationBanner: View {
    let message: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(.body.weight(.semibold))
            .foregroundStyle(TeachLogColors.confirmationForeground(for: colorScheme))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .background(TeachLogColors.confirmationBackground(for: colorScheme), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
    }
}
