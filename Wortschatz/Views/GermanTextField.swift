import SwiftUI
import UIKit

/// A text field that asks iOS for the German keyboard when the person has one enabled in Settings.
/// If no German keyboard is enabled, iOS falls back to the keyboard in use (nothing breaks).
/// SwiftUI has no API for this, so it wraps a `UITextField` that overrides `textInputMode`.
struct GermanTextField: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String
    @Binding var isFocused: Bool
    var isEnabled = true
    var onSubmit: () -> Void = {}

    func makeUIView(context: Context) -> GermanUITextField {
        let field = GermanUITextField()
        field.delegate = context.coordinator
        field.placeholder = placeholder
        field.font = .preferredFont(forTextStyle: .title3)
        field.adjustsFontForContentSizeCategory = true
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = .done
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: GermanUITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        field.isEnabled = isEnabled
        // Moves focus only when it differs, so typing is never interrupted.
        if isFocused, !field.isFirstResponder {
            DispatchQueue.main.async { field.becomeFirstResponder() }
        } else if !isFocused, field.isFirstResponder {
            DispatchQueue.main.async { field.resignFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: GermanTextField

        init(_ parent: GermanTextField) { self.parent = parent }

        @objc func textChanged(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        // These callbacks can fire synchronously during a SwiftUI view update (e.g. when the
        // field is disabled or removed while focused), so the binding is written on the next turn.
        func textFieldDidBeginEditing(_ textField: UITextField) { setFocused(true) }
        func textFieldDidEndEditing(_ textField: UITextField) { setFocused(false) }

        private func setFocused(_ value: Bool) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.parent.isFocused != value else { return }
                self.parent.isFocused = value
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            textField.resignFirstResponder()
            return true
        }
    }
}

final class GermanUITextField: UITextField {
    /// The enabled German keyboard, if any; otherwise the default choice of iOS.
    override var textInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage?.hasPrefix("de") == true }
            ?? super.textInputMode
    }
}
