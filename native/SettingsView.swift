import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var selection = 0
    @State private var removing = false
    @State private var resetting = false
    private let triggers = (3...32).map { "Mouse\($0)" } + (13...20).map { "F\($0)" }
    private let presets = ["Copy": "CMD+C", "Paste": "CMD+V", "Save": "CMD+S", "Undo": "CMD+Z",
                           "Previous Space (Control–Left)": "CTRL+LEFT", "Next Space (Control–Right)": "CTRL+RIGHT",
                           "Command–Left": "CMD+LEFT", "Command–Right": "CMD+RIGHT", "Mission Control": "CTRL+UP",
        "Screenshot": "CMD+SHIFT+4", "Spotlight": "CMD+SPACE", "Switch app": "CMD+TAB",
        "Cut":"CMD+X","Redo":"CMD+SHIFT+Z","Select all":"CMD+A","Find":"CMD+F","Print":"CMD+P",
        "New tab":"CMD+T","Close tab":"CMD+W","Reopen tab":"CMD+SHIFT+T","Next tab":"CTRL+TAB",
        "Previous tab":"CTRL+SHIFT+TAB","Show desktop":"CMD+F3","Hide app":"CMD+H",
        "Minimize":"CMD+M","Full screen":"CTRL+CMD+F","Emoji":"CTRL+CMD+SPACE",
        "Lock screen":"CTRL+CMD+Q","App windows":"CTRL+DOWN","Force Quit dialog":"OPT+CMD+ESC",
        "New window":"CMD+N","Open":"CMD+O","Back":"CMD+[","Forward":"CMD+]"]

    private func action(_ path: WritableKeyPath<GestureBinding, String?>) -> Binding<String> {
        Binding(get: {
            guard model.draft.bindings.indices.contains(selection) else { return "" }
            return model.draft.bindings[selection][keyPath: path] ?? ""
        }, set: { value in
            guard model.draft.bindings.indices.contains(selection) else { return }
            let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            model.draft.bindings[selection][keyPath: path] = value.isEmpty ? nil : value
        })
    }
    private func actionRow(_ title: String, path: WritableKeyPath<GestureBinding, String?>) -> some View {
        shortcutRow(title, value: action(path))
    }
    private func shortcutRow(_ title: String, value: Binding<String>) -> some View {
        HStack {
            Text(title).frame(width: 85, alignment: .leading)
            TextField("No action", text: value).textFieldStyle(.roundedBorder)
            Menu("Preset") {
                Button("No action") { value.wrappedValue = "" }
                ForEach(presets.keys.sorted(), id: \.self) { name in
                    Button(name) { value.wrappedValue = presets[name] ?? "" }
                }
            }.frame(width: 85)
        }
    }
    private var wheel: Binding<ActionRing> {
        Binding(get: {
            guard model.draft.bindings.indices.contains(selection) else { return ActionRing(enabled:false) }
            return model.draft.bindings[selection].ring ?? ActionRing(enabled:false)
        }, set: { value in
            if model.draft.bindings.indices.contains(selection) { model.draft.bindings[selection].ring = value }
        })
    }
    private func slot(_ i: Int) -> Binding<String> {
        Binding(get: { wheel.wrappedValue.slots[i] ?? "" }, set: { text in
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            wheel.wrappedValue.slots[i] = value.isEmpty ? nil : value
        })
    }
    private var ringEditor: some View {
        VStack(alignment:.leading) {
            Text("Hold, point and release. Center or Esc cancels. Click and swipe mappings are kept but inactive.").font(.caption)
            ForEach(0..<8, id: \.self) { i in
                shortcutRow(ActionRing.directions[i], value: slot(i))
            }
            HStack {
                Button("Rotate left") { wheel.wrappedValue.rotate(right:false) }
                Button("Rotate right") { wheel.wrappedValue.rotate(right:true) }
                Button("Ring defaults…") { resetting = true }
                    .confirmationDialog("Reset this ring?",isPresented:$resetting) {
                        Button("Reset eight actions",role:.destructive) { wheel.wrappedValue = ActionRing() }
                    }
            }
        }
    }
    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Toggle("Enable gestures", isOn: Binding(get: { model.running }, set: { model.setEnabled($0) }))
                Spacer()
                Button("Request Permissions") { model.requestPermissions() }
            }
            Text("Hold a trigger and move for one gesture. Release without a gesture for the click action. No timer or repeat.")
                .font(.callout).foregroundColor(.secondary)
            HStack {
                Text("Distance")
                TextField("Points", value: $model.draft.distance, format: .number).frame(width: 75)
                Text("screen points").foregroundColor(.secondary)
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading) {
                    Text("Buttons / keys").font(.headline)
                    List(model.draft.bindings.indices, id: \.self) { index in
                        Button { selection = index } label: {
                            Text(model.draft.bindings[index].trigger + (model.draft.bindings[index].ring?.enabled == true ? " · Ring" : ""))
                                .fontWeight(selection == index ? .bold : .regular)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                    }.frame(width: 130, height: 245)
                    HStack {
                        Button("Add") {
                            if let name = triggers.first(where: { name in !model.draft.bindings.contains(where: { $0.trigger == name }) }) {
                                model.draft.bindings.append(.init(trigger: name, tapPassthrough: true))
                                selection = model.draft.bindings.count - 1
                            }
                        }.disabled(model.draft.bindings.count >= 32)
                        Button("Remove") { removing = true }.disabled(model.draft.bindings.isEmpty)
                        .confirmationDialog("Remove this trigger and its mappings?",isPresented:$removing) {
                            Button("Remove",role:.destructive) {
                            if model.draft.bindings.indices.contains(selection) {
                                model.draft.bindings.remove(at: selection)
                                selection = max(0, min(selection, model.draft.bindings.count - 1))
                            }
                        }
                        }
                    }
                }
                if model.draft.bindings.indices.contains(selection) {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("Trigger", selection: $model.draft.bindings[selection].trigger) {
                            let current = model.draft.bindings[selection].trigger
                            ForEach(triggers.contains(current) ? triggers : triggers + [current], id: \.self) { name in Text(name).tag(name) }
                        }
                        Toggle("Action ring", isOn: wheel.enabled)
                        if wheel.wrappedValue.enabled { ringEditor } else {
                        Toggle("Normal tap if no click action", isOn: $model.draft.bindings[selection].tapPassthrough)
                        actionRow("Click action", path: \.clickAction)
                        Divider()
                        actionRow("Left", path: \.left)
                        actionRow("Right", path: \.right)
                        actionRow("Up", path: \.up)
                        actionRow("Down", path: \.down)
                        }
                    }
                } else {
                    Text("Add a button or function-key trigger to configure actions.").frame(maxWidth: .infinity)
                }
            }
            Text("Mouse4/5 usually mean Back/Forward, but driver mappings vary. F13–F20 require a real held key-down/up pair. Shortcuts use Mac key positions; non-US layouts need testing.")
                .font(.caption).foregroundColor(.secondary)
            HStack {
                Button("Test Space left") { model.input.testSpace(123) }.disabled(!model.running)
                Button("Test Space right") { model.input.testSpace(124) }.disabled(!model.running)
                Text("Tests Control + arrow independently of your mouse.").font(.caption)
            }
            Text("For Spaces, use the shortcut set on this Mac under Keyboard → Keyboard Shortcuts → Mission Control. Save and Apply before testing.")
                .font(.caption).foregroundColor(.secondary)
            Text("If a swipe shows no result below, try a shorter distance (for example, 80 points) and check the trigger assignment.")
                .font(.caption).foregroundColor(.secondary)
            if !model.lastAction.isEmpty {
                Text(model.lastAction).font(.caption).foregroundColor(.secondary)
            }
            Text(model.status).font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Button("Export…") { model.exportSettings() }
                Button("Restore…") {
                    model.restoreSettings()
                    if !model.draft.bindings.indices.contains(selection) { selection = 0 }
                }
                Button("Revert Edits") {
                    model.revertEdits()
                    if !model.draft.bindings.indices.contains(selection) { selection = 0 }
                }
                Spacer()
                Button(model.loginStatus == .enabled || model.loginStatus == .requiresApproval
                       ? "Remove Login Item" : "Open at Login") { model.changeLoginItem() }
            }
            if model.loginStatus == .requiresApproval {
                Text("Login item needs approval in System Settings → General → Login Items.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Toggle("Remember enabled or paused state when GestureLite opens", isOn: $model.resumeAtLaunch)
            HStack {
                Button("Open Configuration") { model.openConfiguration() }
                Spacer()
                Button("Save and Apply") { model.save() }.keyboardShortcut("s", modifiers: .command)
            }
        }.padding(20)
        }.frame(width: 710, height: 640)
    }
}
