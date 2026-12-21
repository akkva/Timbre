import AppKit
import SwiftUI

struct SearchDismissLifecycleModifier: ViewModifier {
  let isSearchPresented: Bool
  let isSearchingLocal: Bool
  let isAnySearchVisible: Bool
  let onAppearSync: () -> Void
  let onDisappearSync: () -> Void
  let onMonitorStateChange: () -> Void

  func body(content: Content) -> some View {
    content
      .onAppear(perform: onAppearSync)
      .onDisappear(perform: onDisappearSync)
      .onChange(of: isSearchPresented) { _, _ in
        onMonitorStateChange()
      }
      .onChange(of: isSearchingLocal) { _, _ in
        onMonitorStateChange()
      }
      .onChange(of: isAnySearchVisible) { _, _ in
        onMonitorStateChange()
      }
  }
}

final class WeakSearchFieldBox {
  weak var field: NSSearchField?
}

struct MacSearchFieldRepresentable: NSViewRepresentable {
  let placeholder: String
  @Binding var text: String
  let shouldFocus: Bool
  let focusToken: Int
  let fieldBox: WeakSearchFieldBox
  let onFocusChange: (Bool) -> Void
  let onEscape: () -> Void

  final class Coordinator: NSObject, NSSearchFieldDelegate {
    var parent: MacSearchFieldRepresentable
    var lastFocusToken = 0
    var didFocusOnAppear = false
    weak var field: NSSearchField?

    init(parent: MacSearchFieldRepresentable) {
      self.parent = parent
    }

    @objc func clearClicked(_ sender: Any?) {
      guard let field else {
        parent.text = ""
        return
      }
      if !field.stringValue.isEmpty {
        field.stringValue = ""
        parent.text = ""
      } else {
        parent.onEscape()
      }
    }

    func controlTextDidChange(_ obj: Notification) {
      guard let field = obj.object as? NSSearchField else { return }
      if let textView = field.currentEditor() as? NSTextView, textView.hasMarkedText() {
        return
      }
      if parent.text != field.stringValue {
        parent.text = field.stringValue
      }
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
      parent.onFocusChange(true)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
      guard let field = obj.object as? NSSearchField else {
        parent.onFocusChange(false)
        return
      }
      let current = field.stringValue
      if parent.text != current {
        parent.text = current
      }
      if current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        parent.onFocusChange(false)
      }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector)
      -> Bool
    {
      if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
        parent.onEscape()
        return true
      }
      return false
    }
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeNSView(context: Context) -> NSSearchField {
    let field = NSSearchField()
    context.coordinator.field = field
    fieldBox.field = field
    field.delegate = context.coordinator
    field.font = .systemFont(ofSize: 13)
    field.sendsSearchStringImmediately = true
    field.sendsWholeSearchString = false
    field.placeholderString = placeholder
    field.stringValue = text

    if let cell = field.cell as? NSSearchFieldCell {
      cell.sendsSearchStringImmediately = true
      cell.wraps = false
      cell.isScrollable = true
      cell.lineBreakMode = .byClipping
      cell.cancelButtonCell?.target = context.coordinator
      cell.cancelButtonCell?.action = #selector(Coordinator.clearClicked(_:))
    }
    return field
  }

  func updateNSView(_ field: NSSearchField, context: Context) {
    context.coordinator.parent = self
    context.coordinator.field = field
    fieldBox.field = field
    if field.placeholderString != placeholder {
      field.placeholderString = placeholder
    }
    let editor = field.currentEditor() as? NSTextView
    let hasMarkedText = editor?.hasMarkedText() == true
    let isEditingThisField = editor != nil && field.window?.firstResponder === editor
    if !hasMarkedText && !isEditingThisField && field.stringValue != text {
      field.stringValue = text
    }

    let needsFocus =
      shouldFocus
      && (!context.coordinator.didFocusOnAppear || context.coordinator.lastFocusToken != focusToken)
    if needsFocus {
      let token = focusToken
      DispatchQueue.main.async {
        guard let window = field.window else { return }
        let currentEditor = field.currentEditor()
        if window.firstResponder !== field && window.firstResponder !== currentEditor {
          window.makeFirstResponder(field)
        }
        context.coordinator.didFocusOnAppear = true
        context.coordinator.lastFocusToken = token
      }
    }
  }
}
