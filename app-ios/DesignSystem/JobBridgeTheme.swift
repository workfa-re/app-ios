import SwiftUI

enum JobBridgeTheme {
    static let buttonBlue = Color(red: 36 / 255, green: 87 / 255, blue: 214 / 255)
    static let accent = Color("AccentColor")
    static let canvas = Color("Canvas")
    static let fieldSurface = Color("FieldSurface")

    static let pageInset: CGFloat = 22
    static let columnWidth: CGFloat = 520
}

enum JobBridgeTypography {
    static let regularName = "SourceSans3-Regular"
    static let inputSize: CGFloat = 20
    static let title = Font.custom("SourceSans3-Bold", size: 38, relativeTo: .largeTitle)
    static let label = Font.custom("SourceSans3-Semibold", size: 18, relativeTo: .headline)
    static let body = Font.custom(regularName, size: inputSize, relativeTo: .body)
    static let detail = Font.custom(regularName, size: 17, relativeTo: .subheadline)
}
