import SwiftUI
import AppKit
import TaskwarriorCore

@main
struct TaskwarriorApp: App {
    @State private var model = AppModel()

    init() {
        // Lets `swift run` (no app bundle) still show a window and menu bar.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        Window("Taskwarrior", id: "main") {
            ContentView()
                .environment(model)
                .task {
                    await model.bootstrap()
                    await DebugHooks.run(with: model)
                }
                .onAppear { NSApp.activate(ignoringOtherApps: true) }
                // `taskchampdev://task/<uuid>` back-links from vimango notes.
                .onOpenURL { model.handle(url: $0) }
        }
        .defaultSize(width: 980, height: 640)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Show as List") { model.displayMode = .list }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Show Raw Output") { model.displayMode = .text }
                    .keyboardShortcut("2", modifiers: .command)
                Divider()
                Button("Increase Font Size") { model.adjustFontSize(by: 1) }
                    .keyboardShortcut("=", modifiers: .command)
                Button("Decrease Font Size") { model.adjustFontSize(by: -1) }
                    .keyboardShortcut("-", modifiers: .command)
                Button("Reset Font Size") { model.resetFontSize() }
                    .keyboardShortcut("0", modifiers: .command)
                // How far a long description may wrap in the list; short ones stay one line.
                Picker("Max Lines per Task", selection: Binding(get: { model.descriptionLines },
                                                                 set: { model.descriptionLines = $0 })) {
                    ForEach(Array(DescriptionLines.range), id: \.self) { Text("\($0)").tag($0) }
                }
                Divider()
                Button(model.logExpanded ? "Hide Output Pane" : "Show Output Pane") { model.logExpanded.toggle() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard and Commands") { model.helpOpen = true }
                    .keyboardShortcut("?", modifiers: .command)
            }
            CommandMenu("Task") {
                Button("Refresh View") { model.refreshCurrentView() }
                    .keyboardShortcut("r", modifiers: .command)
                Button("Focus Command Field") { model.focusCommandField() }
                    .keyboardShortcut("l", modifiers: .command)
                Divider()
                Button("Clear Output") { model.clearLog() }
                    .keyboardShortcut("k", modifiers: .command)
            }
        }
    }
}
