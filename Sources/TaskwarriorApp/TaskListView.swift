import AppKit
import SwiftUI
import TaskwarriorCore

/// The current report drawn as native one-line rows (styled after taskchamp's task cells):
/// description in the system font, its project / priority / tag badges, and a short due date.
/// Follows the system appearance, unlike the verbatim text view.
struct TaskListView: View {
    @Environment(AppModel.self) private var model
    var tasks: [TaskItem]
    var generation: Int
    var preserveScroll: Bool

    private var fontSize: Double { model.fontSize }

    /// The model owns it: a command lands it on a task (`ListLanding`).
    private var selection: String? { model.selectedUUID }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                List(selection: $model.selectedUUID) {
                    ForEach(tasks) { task in
                        TaskRow(task: task, pins: model.listPins, fontSize: fontSize,
                                maxLines: model.descriptionLines,
                                isEditing: model.editingUUID == task.uuid,
                                commit: { text in
                                    endEditing(task)
                                    model.setDescription(text, of: task)
                                },
                                cancel: { endEditing(task) },
                                toCommandLine: {
                                    endEditing(task)
                                    model.focusCommandField()
                                }) {
                            model.openVimangoNote(for: task)
                        }
                            .tag(task.uuid)
                            .id(task.uuid)
                            // The selected row is painted here, in vimango_hybrid's gray; the
                            // table's own (blue) highlight is off (`PlainSelectionStyle`).
                            .listRowBackground(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(task.uuid == selection ? ListPalette.selection : Color.clear)
                            )
                            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 7))
                            // Lines between tasks only where rows can differ in height, so
                            // it shows at a glance how many lines each description has.
                            // The system's separator colour, so it suits either appearance.
                            .listRowSeparator(model.descriptionLines > 1 ? .visible : .hidden)
                    }
                }
                // Plain, as in vimango_hybrid's note list: it honours the row-height floor and
                // the zero vertical insets, which set the 20pt pitch (inset and sidebar don't).
                .listStyle(.plain)
                .environment(\.defaultMinListRowHeight, model.descriptionLines > 1 ? TaskRow.spacedMinHeight : 20)
                // The list's own background off, so the palette's behind it shows through.
                .scrollContentBackground(.hidden)
                .alternatingRowBackgrounds(.disabled)
                .background(PlainSelectionStyle())
                .contextMenu(forSelectionType: String.self) { uuids in
                    if let task = task(for: uuids) { menu(for: task) }
                } primaryAction: { uuids in
                    if let task = task(for: uuids) { model.perform("information", on: task) }
                }
                // Applied first, so it runs last (SwiftUI asks the outermost handler first) and
                // gets only the keys the handlers below leave: a letter or digit with no binding
                // does nothing. Otherwise the list's type-select jumps to the next row starting
                // with it (and beeps on a quick repeat), and letters are actions here (`RowKey`).
                // The table's `allowsTypeSelect` doesn't reach SwiftUI's own type-select.
                .onKeyPress(characters: .alphanumerics, phases: [.down, .repeat]) { press in
                    guard press.modifiers.subtracting(.shift).isEmpty, model.editingUUID == nil else { return .ignored }
                    return .handled
                }
                // While a description is edited its keys belong to the text field.
                // One-key actions on the selected task (`RowKey`). Held keys don't repeat, and a
                // key taken does nothing for a task it can't change, rather than beep.
                .onKeyPress(keys: Set(RowKey.keys.map { KeyEquivalent($0) }), phases: .down) { press in
                    guard press.modifiers.isEmpty, model.editingUUID == nil,
                          let task = task(for: selection.map { [$0] } ?? []) else { return .ignored }
                    if let command = RowKey.command(for: press.key.character, on: task) {
                        model.performFromKey(command, on: task)
                    }
                    return .handled
                }
                .onKeyPress(.return) {
                    guard model.editingUUID == nil, let task = task(for: selection.map { [$0] } ?? []) else { return .ignored }
                    model.perform("information", on: task)
                    return .handled
                }
                .onKeyPress(keys: ["e"]) { press in
                    guard press.modifiers.isEmpty, model.editingUUID == nil,
                          let task = task(for: selection.map { [$0] } ?? []), !task.isDeleted else { return .ignored }
                    model.editingUUID = task.uuid
                    return .handled
                }
                // vi's j / k, as Down / Up; from no selection, either picks the first row.
                .onKeyPress(keys: ["j", "k"]) { press in
                    guard press.modifiers.isEmpty, model.editingUUID == nil, !tasks.isEmpty else { return .ignored }
                    let index = tasks.firstIndex { $0.uuid == selection }
                    let next = index.map { min(max($0 + (press.key == "j" ? 1 : -1), 0), tasks.count - 1) } ?? 0
                    model.selectedUUID = tasks[next].uuid
                    proxy.scrollTo(tasks[next].uuid)
                    return .handled
                }
                .onKeyPress(characters: [":"]) { _ in
                    guard model.editingUUID == nil else { return .ignored }
                    model.focusCommandField()
                    return .handled
                }
                .onKeyPress(characters: ["?"]) { _ in
                    guard model.editingUUID == nil else { return .ignored }
                    model.helpOpen = true
                    return .handled
                }
                .onChange(of: generation) {
                    if !preserveScroll, let first = tasks.first { proxy.scrollTo(first.uuid, anchor: .top) }
                    // Where the command landed, e.g. a new task further down.
                    if let selection { proxy.scrollTo(selection) }
                }
                .onAppear {
                    if let selection { proxy.scrollTo(selection) }
                }
                .overlay {
                    if tasks.isEmpty {
                        ContentUnavailableView("No matching tasks", systemImage: "checkmark.circle")
                    }
                }
            }
        }
        .background(ListPalette.background)
    }

    /// Report ▾ · context ▾ · project ▾, then the rest of the typed filter with its ✕, and the count.
    /// The menus run a new command line through the model, like a typed one.
    private var header: some View {
        HStack(spacing: 6) {
            if let listing = model.listing {
                reportMenu(listing)
                separator
                contextMenu
                // Only when it can narrow the list (a context pinning a project with no
                // subprojects leaves nothing), or to clear a typed project.
                if listing.project != nil || !model.projectChoices.isEmpty {
                    separator
                    projectMenu(listing)
                }
                if !listing.filterText.isEmpty {
                    separator
                    Text(listing.filterText)
                        .font(.system(size: fontSize, weight: .semibold))
                        .truncationMode(.middle)
                    Button { model.clearFilter() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: fontSize - 1))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Clear the filter (clear); the report and project stay")
                }
            }
            Text(tasks.count == 1 ? "1 task" : "\(tasks.count) tasks")
                .font(.system(size: fontSize - 1))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var separator: some View {
        Text("·").foregroundStyle(.secondary)
    }

    private func reportMenu(_ listing: ListingView) -> some View {
        let reports = model.reportChoices
        return Menu {
            ForEach(reports.main, id: \.self) { checkItem($0, isOn: $0 == listing.report) { model.showReport($0) } }
            if !reports.variants.isEmpty {
                Section("Same tasks as list, other sort") {
                    ForEach(reports.variants, id: \.self) { checkItem($0, isOn: $0 == listing.report) { model.showReport($0) } }
                }
            }
        } label: {
            menuLabel(listing.report)
        }
        .headerMenuStyle()
        .help("Report")
    }

    private var contextMenu: some View {
        let current = model.currentContext == "none" ? "" : model.currentContext
        return Menu {
            checkItem("No context", isOn: current.isEmpty) { _ in model.switchContext("none") }
            Divider()
            ForEach(model.contexts, id: \.self) { checkItem($0, isOn: $0 == current) { model.switchContext($0) } }
        } label: {
            menuLabel(current.isEmpty ? "no context" : current, dimmed: current.isEmpty)
        }
        .headerMenuStyle()
        .help("Context (changes it for the command line too)")
    }

    private func projectMenu(_ listing: ListingView) -> some View {
        Menu {
            checkItem("All projects", isOn: listing.project == nil) { _ in model.showProject(nil) }
            Divider()
            ProjectMenuItems(nodes: model.projectChoices, selected: listing.project) { model.showProject($0) }
        } label: {
            if let project = listing.project {
                // Relative to the context, as the rows are (`infra` under `work`).
                menuLabel(model.headerPins.shownProject(project) ?? project)
            } else {
                menuLabel("all projects", dimmed: true)
            }
        }
        .headerMenuStyle()
        .help("Project")
    }

    private func menuLabel(_ text: String, dimmed: Bool = false) -> some View {
        Text(text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(dimmed ? .secondary : .primary)
    }

    /// A menu item with a checkmark when it is the current choice.
    private func checkItem(_ title: String, isOn: Bool, action: @escaping (String) -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { isOn }, set: { _ in action(title) }))
    }

    /// Closes `task`'s editor unless another row's has opened since (its focus loss comes late).
    /// Focus is the field's business (`ViLineField`).
    private func endEditing(_ task: TaskItem) {
        guard model.editingUUID == task.uuid else { return }
        model.editingUUID = nil
    }

    private func task(for uuids: Set<String>) -> TaskItem? {
        guard uuids.count == 1, let uuid = uuids.first else { return nil }
        return tasks.first { $0.uuid == uuid }
    }

    @ViewBuilder
    private func menu(for task: TaskItem) -> some View {
        if task.isPending {
            Button("Done") { model.perform("done", on: task) }
            Button(task.isActive ? "Stop" : "Start") { model.perform(task.isActive ? "stop" : "start", on: task) }
        }
        Button("Show Info") { model.perform("information", on: task) }
        if !task.isDeleted {
            Button("Edit Description") {
                model.selectedUUID = task.uuid
                model.editingUUID = task.uuid
            }
        }
        Button(task.hasVimangoNote ? "Open vimango Note" : "Create vimango Note") { model.openVimangoNote(for: task) }
        Divider()
        Button("Copy UUID") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(task.uuid, forType: .string)
        }
        if !task.isDeleted {
            Button("Copy UUID to Link Note") { model.copyUUIDToLinkNote(for: task) }
        }
        if !task.isDeleted {
            Divider()
            Button("Delete…", role: .destructive) { model.perform("delete", on: task) }
        }
    }
}

/// Projects as nested menus. A project with subprojects is a submenu that starts with the
/// project itself, since a submenu's own title can't be picked.
private struct ProjectMenuItems: View {
    let nodes: [ProjectNode]
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        ForEach(nodes) { node in
            if node.children.isEmpty {
                item(node)
            } else {
                Menu(node.label) {
                    item(node)
                    Divider()
                    // Type-erased: a view can't contain its own opaque type.
                    AnyView(ProjectMenuItems(nodes: node.children, selected: selected, pick: pick))
                }
            }
        }
    }

    private func item(_ node: ProjectNode) -> some View {
        Toggle(node.label, isOn: Binding(get: { node.name == selected }, set: { _ in pick(node.name) }))
    }
}

private extension View {
    /// A borderless pull-down that reads as part of the header text.
    func headerMenuStyle() -> some View {
        menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.visible)
            .fixedSize()
    }
}

private struct TaskRow: View {
    let task: TaskItem
    /// What the context and filters pin. Every row would repeat it, so it gets no badge.
    let pins: FilterPins
    let fontSize: Double
    /// "Max Lines per Task" (`DescriptionLines`), 1 to 5.
    let maxLines: Int
    /// The description is a vi-mode field (`ViLineField`): Return commits, Esc in normal mode or
    /// clicking elsewhere cancels, `:` cancels and goes to the command line.
    let isEditing: Bool
    let commit: (String) -> Void
    let cancel: () -> Void
    let toCommandLine: () -> Void
    let openNote: () -> Void

    @State private var editorMode = ViLineEditor.Mode.normal

    /// By name, so the one tag a row has room for is the same on every refresh.
    private var tags: [String] { pins.shownTags(task.tags) }

    /// The first line's width and its icons' and badges' width, which don't depend on the
    /// description, so splitting it can't change them. Zero until measured.
    @State private var lineWidth: CGFloat = 0
    @State private var detailsWidth: CGFloat = 0

    private static let spacerMinLength: CGFloat = 8
    /// With "Max Lines per Task" above 1: the air above and below a row's text, and the floor
    /// that keeps one-line rows with and without badges (which are 2pt taller) the same height.
    static let spacedPadding: CGFloat = 4
    static let spacedMinHeight: CGFloat = 26

    private var hasBadges: Bool {
        pins.shownProject(task.project) != nil || pins.shownPriority(task.priority).flatMap(priorityColor) != nil
            || !tags.isEmpty
    }

    private var hasDetails: Bool { task.isActive || task.isRecurring || hasBadges }

    /// What the first line leaves the description: the line, less its details and the minimum
    /// spacer, each after a gap of 6. Two points spare, so Core Text's measure never comes out
    /// wider than SwiftUI's.
    private var firstLineWidth: CGFloat {
        lineWidth - (hasDetails ? detailsWidth + 6 : 0) - 6 - Self.spacerMinLength - 2
    }

    /// How far a badge reaches below the description's line: its text's descent plus its 2pt
    /// padding, past the description's descent.
    private var badgeOverhang: CGFloat {
        let badgeDescent = -NSFont.systemFont(ofSize: fontSize - 2).descender
        let titleDescent = -NSFont.systemFont(ofSize: fontSize).descender
        return max(0, badgeDescent + 2 - titleDescent)
    }

    /// As in taskchamp: the description and its icons, followed by its badges, then the due date
    /// and note slot at the right edge. The badges and the right edge are laid out first, so a
    /// long description is what gets cut short; its tooltip has the full text. With "Max Lines
    /// per Task" above 1, a long description is split where its first line ends beside the
    /// badges, and the rest wraps below them, up to the date column (SwiftUI can't flow text
    /// around views). The editor stays one line.
    var body: some View {
        let split = maxLines > 1 && lineWidth > 0 && !isEditing
            ? DescriptionLines.splitFirstLine(of: task.description, width: firstLineWidth, fontSize: fontSize)
            : nil
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if isEditing {
                        editor
                    } else {
                        title(split?.first ?? task.description, lineLimit: split == nil ? maxLines : 1)
                            .accessibilityLabel(task.description)
                    }
                    if hasDetails {
                        details
                            .layoutPriority(1)
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailsWidth = $0 }
                            // Keeps the second line as close as the description's own wrapped lines.
                            .padding(.bottom, split == nil ? 0 : -badgeOverhang)
                    }
                    Spacer(minLength: Self.spacerMinLength)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { lineWidth = $0 }
                if let rest = split?.rest {
                    title(rest, lineLimit: maxLines - 1)
                        // Ends where a first line without badges can, before the spacer.
                        .padding(.trailing, Self.spacerMinLength + 6)
                        .accessibilityHidden(true)
                }
            }
            trailing
                .layoutPriority(1)
        }
        // At one line per task the rows keep vimango_hybrid's 20pt pitch. Above that every row
        // gets some air, since the separators need it and wrapped rows read as blocks.
        .padding(.vertical, maxLines > 1 ? Self.spacedPadding : 0)
        .opacity(task.isCompleted || task.isDeleted ? 0.45 : 1)
    }

    private func title(_ text: String, lineLimit: Int) -> some View {
        Text(text)
            .font(.system(size: fontSize))
            .foregroundStyle(ListPalette.title)
            .lineLimit(lineLimit)
            .truncationMode(.tail)
            .strikethrough(task.isDeleted, color: .red)
            .help(task.description)
    }

    /// The description's icons and badges.
    private var details: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if task.isActive {
                Image(systemName: "play.fill")
                    .font(.system(size: fontSize - 2))
                    .foregroundStyle(.tint)
                    .help("Active")
            }
            if task.isRecurring {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: fontSize - 2))
                    .foregroundStyle(.secondary)
                    .help("Recurring")
            }
            if hasBadges {
                badges
            }
        }
    }

    /// The field, then its mode as a badge (insert stands out, since Esc there doesn't cancel).
    private var editor: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            ViLineField(initialText: task.description, fontSize: fontSize,
                        onCommit: commit, onCancel: cancel, onCommandLine: toCommandLine,
                        onModeChange: { editorMode = $0 })
            Badge(text: editorMode == .normal ? "NORMAL" : "INSERT",
                  color: editorMode == .normal ? .gray : .green, fontSize: fontSize, tintedText: true)
                .monospaced()
        }
    }

    private var badges: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let project = pins.shownProject(task.project) {
                Badge(text: project, color: .blue, fontSize: fontSize, maxWidth: 120)
            }
            if let priority = pins.shownPriority(task.priority), let color = priorityColor(priority) {
                Badge(text: priority, color: color, fontSize: fontSize, tintedText: true)
            }
            // Room for one tag; the rest are counted, and named in the count's tooltip.
            if let tag = tags.first {
                Badge(text: tag, color: .green, fontSize: fontSize, maxWidth: 120)
            }
            if tags.count > 1 {
                Badge(text: "+\(tags.count - 1)", color: .green, fontSize: fontSize)
                    .help(tags.dropFirst().joined(separator: ", "))
            }
        }
    }

    /// The due date and note slot, a column at the right edge.
    private var trailing: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let due = task.due {
                Text(DueText.format(due))
                    .font(.system(size: fontSize - 2))
                    .foregroundStyle(dueColor(due))
                    .lineLimit(1)
            } else if let scheduled = task.scheduled {
                // Without a due date, when it's scheduled (the facts report's "Next" column),
                // marked so it doesn't read as a due date.
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Image(systemName: "calendar")
                    Text(DueText.format(scheduled))
                }
                .font(.system(size: fontSize - 2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help("Scheduled")
            }
            noteSlot
        }
    }

    /// The note icon, or an invisible placeholder of the same width, so dates end at the same
    /// place on every row.
    @ViewBuilder
    private var noteSlot: some View {
        // Same symbol and accent (indigo) as taskchamp's note button.
        let glyph = Image(systemName: "doc.text").font(.system(size: fontSize - 2))
        if task.hasVimangoNote {
            glyph
                .foregroundStyle(.indigo)
                .help("Open the vimango note")
                // A tap gesture, not a Button: List rows capture Button clicks row-wide.
                .onTapGesture(perform: openNote)
        } else {
            glyph
                .hidden()
                .accessibilityHidden(true)
        }
    }

    private func priorityColor(_ priority: String) -> Color? {
        switch priority {
        case "H": return .red
        case "M": return .orange
        case "L": return .green
        default: return nil
        }
    }

    private func dueColor(_ due: Date) -> Color {
        if task.isOverdue() { return .red }
        if Calendar.current.isDateInToday(due), task.isPending { return .orange }
        return .secondary
    }
}

/// Turns off the enclosing table's selection highlight and focus ring (the accent blue) so the rows' own
/// `listRowBackground` shows the selection. The table keeps its selection, so arrows, the
/// context menu and double-click still work. Set again on every update, in case SwiftUI resets it.
private struct PlainSelectionStyle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        // A run-loop turn later: on the first update the view isn't in the hierarchy yet.
        DispatchQueue.main.async { [weak view] in
            guard let view, let table = Self.table(near: view) else { return }
            if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
            // Arrow keys otherwise draw a blue focus ring on the selected row's edge.
            if table.focusRingType != .none { table.focusRingType = .none }
        }
    }

    /// The table this background belongs to: the first one under an ancestor of the view.
    private static func table(near view: NSView) -> NSTableView? {
        var ancestor = view.superview
        while let current = ancestor {
            if let table = firstTable(in: current) { return table }
            ancestor = current.superview
        }
        return nil
    }

    private static func firstTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for subview in view.subviews {
            if let found = firstTable(in: subview) { return found }
        }
        return nil
    }
}

/// A deliberate twin of vimango_hybrid's `ListPalette` (`Organizer/OrganizerView.swift`) so the
/// two apps' lists read as a pair; change both together.
private enum ListPalette {
    static let background = dynamic(light: 0xFF_FF_FF, dark: 0x1E_1E_1E)
    /// The description; ids, badges and dates keep their own secondary and state colours.
    static let title = dynamic(light: 0x33_33_33, dark: 0xDD_DD_DD)
    /// The selected row's fill.
    static let selection = dynamic(light: 0xD4_D4_D4, dark: 0x4D_4D_4D)

    /// Resolves per appearance, so the list repaints itself when the system flips.
    private static func dynamic(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(rgb: dark) : NSColor(rgb: light)
        })
    }
}

private extension NSColor {
    /// `0xRRGGBB`.
    convenience init(rgb: Int) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}

/// Small tinted label for project, priority and tags (taskchamp's `TagBadge`).
private struct Badge: View {
    let text: String
    let color: Color
    let fontSize: Double
    /// Draw the text in the badge colour instead of secondary (used for priority).
    var tintedText = false
    /// Caps a long name at this width; otherwise the badge is as wide as its text.
    var maxWidth: CGFloat?

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(text)
            .font(.system(size: fontSize - 2))
            .lineLimit(1)
            // Its own width up to the cap, never stretched to fill the row.
            .frame(maxWidth: maxWidth)
            .fixedSize()
            .foregroundStyle(tintedText ? AnyShapeStyle(color) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(colorScheme == .dark ? 0.25 : 0.12))
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// Compact due date: "Today", "Tomorrow", "Yesterday" or "Oct 1"; the year only when it isn't
/// this year, and the time only when it isn't midnight (same rules as taskchamp).
enum DueText {
    static func format(_ due: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        var text: String
        if calendar.isDateInToday(due) {
            text = "Today"
        } else if calendar.isDateInTomorrow(due) {
            text = "Tomorrow"
        } else if calendar.isDateInYesterday(due) {
            text = "Yesterday"
        } else if calendar.isDate(due, equalTo: now, toGranularity: .year) {
            text = due.formatted(.dateTime.month(.abbreviated).day())
        } else {
            text = due.formatted(.dateTime.month(.abbreviated).day().year())
        }
        if due != calendar.startOfDay(for: due) {
            text += " " + due.formatted(date: .omitted, time: .shortened)
        }
        return text
    }
}
