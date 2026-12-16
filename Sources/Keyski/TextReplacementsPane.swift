import KeyskiKit
import SwiftUI

struct TextReplacementsPane: View {
    @Bindable var model: AppModel
    @State private var draft: TextReplacement?
    @State private var deleting: TextReplacement?

    var body: some View {
        Form {
            Section {
                Text("Type a shortcut in another app and press Space. Keyski replaces the shortcut and keeps the space. Capitalization matters.")
                    .foregroundStyle(.secondary)
                ForEach($model.replacements) { $rule in
                    HStack(spacing: 10) {
                        Toggle("Enable \(rule.trigger)", isOn: $rule.isEnabled)
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        Text(verbatim: rule.trigger).monospaced().lineLimit(1).truncationMode(.middle)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        VStack(alignment: .leading) {
                            Text(verbatim: rule.expanded()).lineLimit(1)
                            if rule.kind != .text {
                                Text(rule.kind.title).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Edit…") { draft = rule }
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = rule }
                            .labelStyle(.iconOnly).help("Delete replacement")
                    }
                }
                Button("Add Replacement…", systemImage: "plus") { draft = TextReplacement() }
            } footer: {
                Text("Saved on this Mac only. Replacements pause with Keyski. Avoid storing passwords or other secrets here.")
            }
        }
        .formStyle(.grouped)
        .sheet(item: $draft) { rule in
            ReplacementEditor(model: model, rule: rule)
        }
        .alert("Delete “\(deleting?.trigger ?? "")”?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { rule in
            Button("Delete", role: .destructive) { model.replacements.removeAll { $0.id == rule.id } }
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct ReplacementEditor: View {
    let model: AppModel
    @State var rule: TextReplacement
    @Environment(\.dismiss) private var dismiss

    private var duplicate: Bool {
        model.replacements.contains { $0.id != rule.id && $0.trigger == rule.trigger }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(model.replacements.contains { $0.id == rule.id } ? "Edit Replacement" : "Add Replacement")
                .font(.headline)
            Form {
                TextField("Replace", text: $rule.trigger, prompt: Text("e.g. omw"))
                    .autocorrectionDisabled()
                Text(duplicate ? "This shortcut is already in use." : "Use 1–32 ASCII characters without spaces.")
                    .font(.caption).foregroundStyle(duplicate || (!rule.trigger.isEmpty && !rule.validTrigger) ? Color.red : .secondary)
                Picker("With", selection: $rule.kind) {
                    ForEach(TextReplacement.Kind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                if rule.kind == .text {
                    TextField("Text", text: $rule.text, prompt: Text("On my way!"), axis: .vertical)
                        .lineLimit(3...7)
                    if !rule.validOutput && !rule.text.isEmpty {
                        Text("Shorten the replacement to 1,024 UTF-16 units.").foregroundStyle(.red)
                    }
                } else {
                    LabeledContent("Preview", value: rule.expanded())
                    Text("Calculated when you type using this Mac’s clock.").font(.caption).foregroundStyle(.secondary)
                }
                Toggle("Enabled", isOn: $rule.isEnabled)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if rule.kind != .text { rule.text = "" }
                    if let index = model.replacements.firstIndex(where: { $0.id == rule.id }) {
                        model.replacements[index] = rule
                    } else {
                        model.replacements.append(rule)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(duplicate || !rule.validTrigger || !rule.validOutput)
            }
        }
        .padding(24).frame(width: 440)
    }
}
