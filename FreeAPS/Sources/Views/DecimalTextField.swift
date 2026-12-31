import SwiftUI
import UIKit

public struct DecimalTextField: View {
    var placeholder: String
    @Binding var value: Decimal
    var textColor: UIColor
    var textAlignment: NSTextAlignment
    var keyboardType: UIKeyboardType
    var autocapitalizationType: UITextAutocapitalizationType
    var autocorrectionType: UITextAutocorrectionType
    var maxLength: Int?
    var textFieldDidBeginEditing: (() -> Void)?
    var formatter: NumberFormatter
    var autofocus: Bool
    var cleanInput: Bool
    var allowDecimalSeparator: Bool
    var liveEditing: Bool // when true: update the value as the user types; when false: only update the value when the user finishes typing (closes the keyboard)
    var font: UIFont?
    var clearsToZero: Bool // when true: the trash button also sets the value to 0; when false: the old value comes back

    public init(
        _ placeholder: String,
        value: Binding<Decimal>,
        textColor: UIColor = .label,
        textAlignment: NSTextAlignment = .right,
        keyboardType: UIKeyboardType = .decimalPad,
        autocapitalizationType: UITextAutocapitalizationType = .none,
        autocorrectionType: UITextAutocorrectionType = .no,
        maxLength: Int? = nil,
        textFieldDidBeginEditing: (() -> Void)? = nil,
        formatter: NumberFormatter,
        autofocus: Bool = false,
        cleanInput: Bool = true,
        allowDecimalSeparator: Bool = true,
        liveEditing: Bool = false,
        font: UIFont? = nil,
        clearsToZero: Bool = false
    ) {
        self.placeholder = placeholder
        _value = value
        self.autofocus = autofocus
        self.textColor = textColor
        self.textAlignment = textAlignment
        self.keyboardType = keyboardType
        self.autocapitalizationType = autocapitalizationType
        self.autocorrectionType = autocorrectionType
        self.maxLength = maxLength
        self.cleanInput = cleanInput
        self.textFieldDidBeginEditing = textFieldDidBeginEditing
        self.formatter = formatter
        formatter.numberStyle = .decimal
        self.allowDecimalSeparator = allowDecimalSeparator
        self.liveEditing = liveEditing
        self.font = font
        self.clearsToZero = clearsToZero
    }

    @Environment(\.isGlassForm) private var isGlassForm
    @Environment(\.dynamicTypeSize) private var typeSize

    public var body: some View {
        if isGlassForm {
            // The name of the setting gets all of the width which the number does not need
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                core(isBoxed: true).fixedSize()
            }
            .layoutPriority(-1)
        } else {
            core(isBoxed: false)
        }
    }

    private func core(isBoxed: Bool) -> some View {
        DecimalTextFieldCore(
            placeholder: placeholder,
            value: $value,
            textColor: textColor,
            textAlignment: isBoxed ? .right : textAlignment,
            keyboardType: keyboardType,
            autocapitalizationType: autocapitalizationType,
            autocorrectionType: autocorrectionType,
            maxLength: maxLength,
            textFieldDidBeginEditing: textFieldDidBeginEditing,
            formatter: formatter,
            autofocus: autofocus,
            cleanInput: cleanInput,
            allowDecimalSeparator: allowDecimalSeparator,
            liveEditing: liveEditing,
            font: isBoxed ? boxFont : font,
            clearsToZero: clearsToZero,
            isBoxed: isBoxed
        )
    }

    /// Grows with the text size of the user, like the name of the setting
    private var boxFont: UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 17, weight: .bold), compatibleWith: traits)
    }
}

/// A number in a field of its own, on the pages with tiles
private final class BoxedTextField: UITextField {
    private static let margin: CGFloat = 14

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        addTarget(self, action: #selector(showState), for: [.editingDidBegin, .editingDidEnd])
        showState()
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { nil }

    override var text: String? {
        didSet { invalidateIntrinsicContentSize() }
    }

    override var isEnabled: Bool {
        didSet { showState() }
    }

    override var intrinsicContentSize: CGSize {
        // All fields are equally wide, so the numbers stand one below the other. Only a very long number gets more.
        let shown = text.flatMap { $0.isEmpty ? nil : $0 } ?? placeholder ?? ""
        let font = self.font ?? UIFont.systemFont(ofSize: 17)
        let width = ceil((shown as NSString).size(withAttributes: [.font: font]).width)
        return CGSize(
            width: max(width + 2 * Self.margin + 4, ceil(font.pointSize * 4.2)),
            height: max(super.intrinsicContentSize.height + 10, 36)
        )
    }

    override func textRect(forBounds bounds: CGRect) -> CGRect { bounds.insetBy(dx: Self.margin, dy: 0) }
    override func editingRect(forBounds bounds: CGRect) -> CGRect { bounds.insetBy(dx: Self.margin, dy: 0) }

    /// A value which can't be typed here, as the limits of a Dana, has no field
    @objc private func showState() {
        backgroundColor = isEditing ? .systemBackground : isEnabled ? .tertiarySystemFill : .clear
        layer.borderWidth = isEditing ? 2.5 : 0
        layer.borderColor = UIColor.systemBlue.cgColor
        invalidateIntrinsicContentSize()
    }
}

struct DecimalTextFieldCore: UIViewRepresentable {
    var placeholder: String
    @Binding var value: Decimal
    var textColor: UIColor
    var textAlignment: NSTextAlignment
    var keyboardType: UIKeyboardType
    var autocapitalizationType: UITextAutocapitalizationType
    var autocorrectionType: UITextAutocorrectionType
    var maxLength: Int?
    var textFieldDidBeginEditing: (() -> Void)?
    var formatter: NumberFormatter
    var autofocus: Bool
    var cleanInput: Bool
    var allowDecimalSeparator: Bool
    var liveEditing: Bool // when true: update the value as the user types; when false: only update the value when the user finishes typing (closes the keyboard)
    var font: UIFont?
    var clearsToZero: Bool

    let isBoxed: Bool

    private func valueAsText() -> String? {
        /// show no value initially, i.e. empty String
        value == 0 ? "" : formatter.string(for: value)
    }

    func makeUIView(context: Context) -> UITextField {
        let textField: UITextField = isBoxed ? BoxedTextField() : UITextField()
        context.coordinator.textField = textField

        if cleanInput {
            if context.coordinator.cachedToolbar == nil {
                context.coordinator.cachedToolbar = makeDoneToolbar(for: textField, context: context)
            }
            textField.inputAccessoryView = context.coordinator.cachedToolbar
        }

        textField.addTarget(context.coordinator, action: #selector(Coordinator.editingDidBegin), for: .editingDidBegin)
        textField.delegate = context.coordinator
        textField.text = valueAsText()
        textField.placeholder = placeholder
        if let font {
            textField.font = font
            if !isBoxed {
                textField.adjustsFontSizeToFitWidth = true
                textField.minimumFontSize = font.pointSize / 2
                textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            }
        }

        textField.setContentHuggingPriority(.required, for: .vertical)
        textField.setContentCompressionResistancePriority(.required, for: .vertical)

        return textField
    }

    private func makeDoneToolbar(for textField: UITextField, context: Context) -> UIToolbar {
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 50))
        let flexibleSpace = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        let doneButton = UIBarButtonItem(
            image: UIImage(systemName: "keyboard.chevron.compact.down"),
            style: .done,
            target: textField,
            action: #selector(UITextField.resignFirstResponder)
        )
        let clearButton = UIBarButtonItem(
            image: UIImage(systemName: "trash"),
            style: .plain,
            target: context.coordinator,
            action: #selector(Coordinator.clearText)
        )
        let cancelButton = UIBarButtonItem(
            title: NSLocalizedString("Cancel", comment: ""),
            style: .plain,
            target: context.coordinator,
            action: #selector(Coordinator.cancelEdit)
        )

        toolbar
            .items = liveEditing ? [clearButton, flexibleSpace, doneButton] :
            [clearButton, flexibleSpace, cancelButton, doneButton]
        toolbar.sizeToFit()
        return toolbar
    }

    func updateUIView(_ textField: UITextField, context: Context) {
        if !context.coordinator.isEditing || abs(context.coordinator.previousSeenValue - value) > 0.0000001 {
            context.coordinator.previousSeenValue = value
            let newText = valueAsText()
            if textField.text != newText {
                textField.text = newText
            }
        }
        if isBoxed {
            if textField.font != font { textField.font = font }
            let isEnabled = context.environment.isEnabled
            if textField.isEnabled != isEnabled { textField.isEnabled = isEnabled }
        }
        textField.textColor = textColor
        textField.textAlignment = textAlignment
        textField.keyboardType = keyboardType
        textField.autocapitalizationType = autocapitalizationType
        textField.autocorrectionType = autocorrectionType

        if autofocus, !context.coordinator.didBecomeFirstResponder {
            if textField.window != nil, textField.becomeFirstResponder() {
                context.coordinator.didBecomeFirstResponder = true
            }
        } else if !autofocus, context.coordinator.didBecomeFirstResponder {
            context.coordinator.didBecomeFirstResponder = false
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self, maxLength: maxLength)
    }

    fileprivate static let allowedCharacters = CharacterSet(charactersIn: "0123456789,.")

    final class Coordinator: NSObject {
        var parent: DecimalTextFieldCore
        var textField: UITextField?
        let maxLength: Int?
        var didBecomeFirstResponder = false
        let decimalFormatter: NumberFormatter
        var isEditing: Bool = false
        var previousSeenValue: Decimal = 0

        var cachedToolbar: UIToolbar?

        init(_ parent: DecimalTextFieldCore, maxLength: Int?) {
            self.parent = parent
            self.maxLength = maxLength
            decimalFormatter = NumberFormatter()
            decimalFormatter.locale = Locale.current
            decimalFormatter.numberStyle = .decimal
        }

        @objc fileprivate func clearText() {
            textField?.text = ""
            // Else the old number stayed behind the empty field and was saved
            guard parent.clearsToZero else { return }
            parent.value = 0
            previousSeenValue = 0
        }

        @objc func cancelEdit() {
            textField?.text = parent.valueAsText()
            textField?.resignFirstResponder()
        }

        @objc fileprivate func editingDidBegin(_ textField: UITextField) {
            isEditing = true
            DispatchQueue.main.async {
                textField.moveCursorToEnd()
            }
        }

        @objc func textFieldDidEndEditing(_: UITextField) {
            guard let textField = self.textField else { return }

            let proposedText = textField.text ?? ""

            if let number = parent.formatter.number(from: proposedText) {
                let decimalNumber = number.decimalValue
                parent.value = decimalNumber
                textField.text = parent.formatter.string(for: decimalNumber) ?? ""
            } else {
                // invalid input - reset to the original value
                textField.text = parent.valueAsText()
            }
            isEditing = false
        }

        private func handleUpdatedInput() {
            guard parent.liveEditing else { return }
            guard let textField = self.textField else { return }

            let proposedText = textField.text ?? ""

            if let number = parent.formatter.number(from: proposedText) {
                let decimalNumber = number.decimalValue
                parent.value = decimalNumber
                previousSeenValue = decimalNumber
            } else {
                // invalid input, set value to 0
                parent.value = 0
            }
        }
    }
}

extension DecimalTextFieldCore.Coordinator: UITextFieldDelegate {
    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        // Check if the input is a number or the decimal separator
        let isAllowed = DecimalTextFieldCore.allowedCharacters.isSuperset(of: CharacterSet(charactersIn: string))
        if !isAllowed { return false }

        if let text = textField.text {
            let newText = (text as NSString).replacingCharacters(in: range, with: string)

            let decimalSeparatorCount = newText.filter({ $0 == (parent.formatter.decimalSeparator.first ?? ".") }).count
            if decimalSeparatorCount > 1 {
                return false
            }

            textField.text = newText
            handleUpdatedInput()
            return false
        }
        return true
    }

    func textFieldDidBeginEditing(_: UITextField) {
        parent.textFieldDidBeginEditing?()
    }
}

extension UITextField {
    func moveCursorToEnd() {
        dispatchPrecondition(condition: .onQueue(.main))
        let newPosition = endOfDocument
        selectedTextRange = textRange(from: newPosition, to: newPosition)
    }
}

extension UIApplication {
    func endEditing() {
        sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
