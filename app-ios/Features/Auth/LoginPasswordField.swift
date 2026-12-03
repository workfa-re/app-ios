#if os(iOS) || os(visionOS)
import SwiftUI
import UIKit

/// Keep the same editor and insertion point when changing password visibility.
struct LoginPasswordField: UIViewRepresentable {
    @Binding var text: String
    let isRevealed: Bool
    let wantsFocus: Bool
    let focusChanged: (Bool) -> Void
    let onSubmit: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .body) private var pointSize = JobBridgeTypography.inputSize

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.borderStyle = .none
        field.textContentType = .password
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.returnKeyType = .go
        field.isSecureTextEntry = !isRevealed
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.edited), for: .editingChanged)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        field.isEnabled = isEnabled
        if field.font?.pointSize != pointSize || field.font?.fontName != JobBridgeTypography.regularName {
            field.font = UIFont(name: JobBridgeTypography.regularName, size: pointSize) ?? .systemFont(ofSize: pointSize)
        }
        let secure = !isRevealed
        if field.isSecureTextEntry != secure {
            field.restorePassword(text, secure: secure)
        } else if field.text != text {
            field.text = text
        }
        if wantsFocus && !field.isFirstResponder && field.window != nil {
            field.becomeFirstResponder()
        } else if !wantsFocus && field.isFirstResponder {
            field.resignFirstResponder()
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: LoginPasswordField
        init(_ parent: LoginPasswordField) { self.parent = parent }

        @objc func edited(_ field: UITextField) {
            let value = field.text ?? ""
            if parent.text != value { parent.text = value }
        }

        func textFieldDidBeginEditing(_ field: UITextField) {
            if field.isSecureTextEntry && !parent.text.isEmpty {
                field.restorePassword(parent.text, secure: true)
            }
            parent.focusChanged(true)
        }

        func textFieldDidEndEditing(_ field: UITextField) { parent.focusChanged(false) }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }
    }
}

private extension UITextField {
    func restorePassword(_ value: String, secure: Bool) {
        let selection = selectedTextRange.map {
            (offset(from: beginningOfDocument, to: $0.start), offset(from: beginningOfDocument, to: $0.end))
        }
        isSecureTextEntry = secure
        if secure && isFirstResponder && !value.isEmpty {
            // UIKit can replace the whole password on its first insertion after
            // masking. Reinsert the existing value before accepting further typing.
            text = nil
            insertText(value)
        } else {
            text = value
        }
        if let selection,
           let start = position(from: beginningOfDocument, offset: selection.0),
           let end = position(from: beginningOfDocument, offset: selection.1) {
            selectedTextRange = textRange(from: start, to: end)
        }
        clearsOnInsertion = false
    }
}
#endif
