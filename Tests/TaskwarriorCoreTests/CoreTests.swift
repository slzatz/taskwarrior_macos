import XCTest
@testable import TaskwarriorCore

final class TokenizerTests: XCTestCase {
    func testQuotesAndEscapes() {
        XCTAssertEqual(ShellTokenizer.tokenize(#"add "Buy milk" due:tomorrow"#), ["add", "Buy milk", "due:tomorrow"])
        XCTAssertEqual(ShellTokenizer.tokenize(#"add it\'s\ fine"#), ["add", "it's fine"])
        XCTAssertEqual(ShellTokenizer.tokenize("  5   done  "), ["5", "done"])
        XCTAssertEqual(ShellTokenizer.tokenize(""), [])
    }

    func testJoinRoundTrips() {
        let tokens = ["add", "Buy milk", "due:tomorrow"]
        XCTAssertEqual(ShellTokenizer.tokenize(ShellTokenizer.join(tokens)), tokens)
    }

    func testJoinKeepsFreeTextOneToken() {
        let tokens = ["modify", #"description:say "hi", it's a\b +x project:y"#, "description:tab\there", "description:-x -- y", ""]
        XCTAssertEqual(ShellTokenizer.tokenize(ShellTokenizer.join(tokens)), tokens)
    }
}

final class ParsedCommandTests: XCTestCase {
    let catalog = CommandCatalog.fallback

    func testFilterCommandArguments() {
        let p = ParsedCommand.parse("task 5 done", catalog: catalog)
        XCTAssertEqual(p.tokens, ["5", "done"])
        XCTAssertEqual(p.command?.name, "done")
        XCTAssertEqual(p.filter, ["5"])
        XCTAssertEqual(p.arguments, [])
        XCTAssertEqual(p.displayString, "task 5 done")
    }

    func testAbbreviationAndAlias() {
        XCTAssertEqual(ParsedCommand.parse("nex", catalog: catalog).command?.name, "next")
        // Ambiguous prefixes (next/news/newest) are filter words to taskwarrior, not commands.
        XCTAssertNil(ParsedCommand.parse("ne", catalog: catalog).command)
        XCTAssertEqual(ParsedCommand.parse("info", catalog: catalog).command?.name, "information")
        XCTAssertEqual(ParsedCommand.parse("3 rm", catalog: catalog).command?.name, "delete")
        XCTAssertEqual(ParsedCommand.parse("sync", catalog: catalog).command?.name, "synchronize")
        // "d" is ambiguous and too short.
        XCTAssertNil(ParsedCommand.parse("d", catalog: catalog).command)
    }

    func testFilterOnlyUsesDefaultCommand() {
        let p = ParsedCommand.parse("project:work +urgent", catalog: catalog)
        XCTAssertNil(p.command)
        XCTAssertEqual(p.filter, ["project:work", "+urgent"])
        XCTAssertEqual(p.effectiveCommand(in: catalog)?.name, "next")
    }

    /// Checked against taskwarrior 3.5 with `rc.debug.parser=1`.
    func testOneIdOrUUIDAloneShowsInformation() {
        func command(_ line: String) -> String? {
            ParsedCommand.parse(line, catalog: catalog).effectiveCommand(in: catalog)?.name
        }
        for line in ["1", "12", "0", "1.5", "1e3", "3796398a", "3796398A-53", "3796398a-",
                     "3796398a-53e2-420a-9430-1266ca3ff474", "task 4"] {
            XCTAssertEqual(command(line), "information", line)
        }
        for line in ["1 2", "1,2", "1-2", "01", "-1", "1 +x", "+x 1", "1 rc.color=off", "rc.color=off 1",
                     "deadbee", "3796398a5", "0x1f", "3796398a-53e2-420a-9430-1266ca3ff474x"] {
            XCTAssertEqual(command(line), "next", line)
        }
        XCTAssertEqual(command("1 done"), "done")
    }

    func testFirstCommandWordWins() {
        let p = ParsedCommand.parse("add list the groceries", catalog: catalog)
        XCTAssertEqual(p.command?.name, "add")
        XCTAssertEqual(p.arguments, ["list", "the", "groceries"])
    }

    func testOverridesAreNotCommands() {
        let p = ParsedCommand.parse("rc.context=none list", catalog: catalog)
        XCTAssertEqual(p.command?.name, "list")
        XCTAssertEqual(p.filter, ["rc.context=none"])
    }
}

final class DisplayPolicyTests: XCTestCase {
    let catalog = CommandCatalog.fallback

    func action(_ line: String) -> DisplayAction {
        DisplayPolicy.action(for: ParsedCommand.parse(line, catalog: catalog), catalog: catalog)
    }

    func testPolicies() {
        XCTAssertEqual(action("next"), .replaceDisplay(remember: true))
        XCTAssertEqual(action("project:work"), .replaceDisplay(remember: true))
        XCTAssertEqual(action("calendar"), .replaceDisplay(remember: true))
        XCTAssertEqual(action("5 info"), .replaceDisplay(remember: false))
        XCTAssertEqual(action("5 done"), .logAndRefresh)
        XCTAssertEqual(action("sync"), .logAndRefresh)
        XCTAssertEqual(action("context personal"), .logOnly)
        XCTAssertEqual(action("show"), .logOnly)
        XCTAssertEqual(action("export"), .logOnly)
        XCTAssertEqual(action("task help"), .replaceDisplay(remember: false))
        XCTAssertEqual(action("version"), .logOnly)
        if case .refuse = action("5 edit") {} else { XCTFail("edit should be refused") }
    }

    func testAppCommand() {
        XCTAssertEqual(AppCommand(line: "help"), .help)
        XCTAssertEqual(AppCommand(line: "  h "), .help)
        XCTAssertEqual(AppCommand(line: "?"), .help)
        // Taskwarrior's own help, and anything longer, still run `task`.
        XCTAssertNil(AppCommand(line: "task help"))
        XCTAssertNil(AppCommand(line: "help me"))
        XCTAssertNil(AppCommand(line: "Help"))
        XCTAssertEqual(AppCommand(line: " clear "), .clear)
        XCTAssertNil(AppCommand(line: "clear next"))
    }

    func testHeight() {
        func height(_ line: String) -> Int {
            DisplayPolicy.height(for: ParsedCommand.parse(line, catalog: catalog), catalog: catalog, windowRows: 40)
        }
        XCTAssertEqual(height("next"), 0)
        XCTAssertEqual(height("project:work"), 0)
        XCTAssertEqual(height("5 info"), 0)
        XCTAssertEqual(height("burndown"), 40)
        XCTAssertEqual(height("calendar"), 40)
    }

    func testConfirmation() {
        func req(_ line: String, bulk: Int = 3) -> ConfirmationPolicy.Requirement {
            ConfirmationPolicy.requirement(for: ParsedCommand.parse(line, catalog: catalog), catalog: catalog, bulkThreshold: bulk)
        }
        XCTAssertEqual(req("5 delete"), .countAbove(0))
        XCTAssertEqual(req("undo"), .always)
        XCTAssertEqual(req("project:x modify +y"), .countAbove(3))
        XCTAssertEqual(req("project:x modify +y", bulk: 0), .none)
        XCTAssertEqual(req("add foo"), .none)
        XCTAssertEqual(req("next"), .none)
    }
}

final class ANSIParserTests: XCTestCase {
    func testUnderlineAnd256Colours() {
        let runs = ANSIParser.parse("\u{1B}[4mID\u{1B}[0m \u{1B}[38;5;35;48;5;234m65\u{1B}[0m")
        XCTAssertEqual(runs.count, 3)
        XCTAssertEqual(runs[0].text, "ID")
        XCTAssertTrue(runs[0].style.underline)
        XCTAssertEqual(runs[1].text, " ")
        XCTAssertEqual(runs[1].style, .plain)
        XCTAssertEqual(runs[2].style.foreground, .indexed(35))
        XCTAssertEqual(runs[2].style.background, .indexed(234))
    }

    func testAdjacentRunsMerge() {
        let runs = ANSIParser.parse("a\u{1B}[0mb\u{1B}[1mc")
        XCTAssertEqual(runs.map(\.text), ["ab", "c"])
        XCTAssertTrue(runs[1].style.bold)
        XCTAssertEqual(ANSIParser.plainText(runs), "abc")
    }

    func testVerboseOverride() {
        XCTAssertEqual(TaskEnvironment.verboseOverride(from: "affected,override,context,sync"), "affected,sync")
        XCTAssertEqual(TaskEnvironment.verboseOverride(from: "off"), "nothing")
        XCTAssertFalse(TaskEnvironment.verboseOverride(from: "on").contains("override"))
    }
}

final class TaskItemTests: XCTestCase {
    let sample = """
    [
    {"id":3,"description":"Call the office","due":"20261012T040000Z","entry":"20261012T090255Z","modified":"20261012T090306Z","priority":"H","project":"work","status":"pending","uuid":"598b5414-e410-49f4-8376-014443da82b2","annotations":[{"entry":"20261012T090306Z","description":"note"}],"tags":["phone"],"start":"20261013T080000Z","urgency":17.6462},
    {"id":0,"description":"Old thing","end":"20261001T000000Z","entry":"20260901T000000Z","status":"completed","uuid":"d8082a49-32b7-4fe7-bbe4-a9aa8ff3eed6","depends":["598b5414-e410-49f4-8376-014443da82b2"],"recur":"weekly","urgency":0,"myuda":"x"}
    ]
    """

    func testDecodeExport() throws {
        let items = try TaskItem.decodeExport(sample)
        XCTAssertEqual(items.count, 2)
        let first = items[0]
        XCTAssertEqual(first.number, 3)
        XCTAssertEqual(first.project, "work")
        XCTAssertEqual(first.priority, "H")
        XCTAssertEqual(first.tags, ["phone"])
        XCTAssertEqual(first.annotations.map(\.description), ["note"])
        XCTAssertFalse(first.hasVimangoNote)
        XCTAssertTrue(first.isActive)
        XCTAssertEqual(first.due, TaskItem.parseDate("20261012T040000Z"))
        XCTAssertTrue(first.isOverdue(now: TaskItem.parseDate("20261012T050000Z")!))
        XCTAssertFalse(first.isOverdue(now: TaskItem.parseDate("20261012T030000Z")!))

        let second = items[1]
        XCTAssertTrue(second.isCompleted)
        XCTAssertFalse(second.isActive)
        XCTAssertTrue(second.isRecurring)
        XCTAssertEqual(second.depends.count, 1)
        XCTAssertNil(second.due)
    }

    func testVimangoNote() throws {
        let json = #"[{"uuid":"598b5414-e410-49f4-8376-014443da82b2","description":"x","annotations":[{"entry":"20261012T090306Z","description":"called"},{"entry":"20261012T090307Z","description":"vimango"}]}]"#
        XCTAssertTrue(try TaskItem.decodeExport(json)[0].hasVimangoNote)
    }

    func testVimangoNoteURL() throws {
        let items = try TaskItem.decodeExport(sample)
        let url = try XCTUnwrap(items[0].vimangoNoteURL)
        XCTAssertEqual(url.scheme, "vimango")
        XCTAssertEqual(url.host, "task-note")
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.map(\.name), ["uuid", "title", "project"])
        XCTAssertEqual(query.map(\.value), ["598b5414-e410-49f4-8376-014443da82b2", "Call the office", "work"])

        let json = #"[{"uuid":"598b5414-e410-49f4-8376-014443da82b2","description":"Plan & pack?"}]"#
        let bare = try XCTUnwrap(TaskItem.decodeExport(json)[0].vimangoNoteURL)
        let bareQuery = try XCTUnwrap(URLComponents(url: bare, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(bareQuery.map(\.name), ["uuid", "title"])
        XCTAssertEqual(bareQuery[1].value, "Plan & pack?")
    }

    func testTaskchampLink() {
        let uuid = "598b5414-e410-49f4-8376-014443da82b2"
        func link(_ string: String) -> TaskchampLink? { URL(string: string).flatMap(TaskchampLink.init(url:)) }
        XCTAssertEqual(link("taskchampdev://task/\(uuid)"), .open(uuid: uuid))
        XCTAssertEqual(link("taskchampdev://task/\(uuid.uppercased())"), .open(uuid: uuid))
        XCTAssertEqual(link("taskchampdev://task/new?uuid=\(uuid)&title=x"), .new)
        XCTAssertNil(link("taskchampdev://task/not-a-uuid"))
        XCTAssertNil(link("taskchampdev://task/"))
        XCTAssertNil(link("taskchampdev://filter/\(uuid)"))
        XCTAssertNil(link("taskchamp://task/\(uuid)"))
        XCTAssertNil(link("taskchampdev://task/\(uuid)/extra"))
    }

    func testParseDate() {
        let date = TaskItem.parseDate("20261012T040506Z")
        XCTAssertEqual(date?.timeIntervalSince1970, 1_791_777_906)
        XCTAssertNil(TaskItem.parseDate("2026-10-12"))
        XCTAssertNil(TaskItem.parseDate("20261012X040506Z"))
    }
}

final class ReportQueryTests: XCTestCase {
    let catalog = CommandCatalog.fallback
    let config = ["report.next.columns": "id,description", "report.list.columns": "id,description"]

    private func report(_ line: String) -> String? {
        ReportQuery.listableReport(for: ParsedCommand.parse(line, catalog: catalog), catalog: catalog, config: config)
    }

    func testListableReports() {
        XCTAssertEqual(report(""), "next")
        XCTAssertEqual(report("project:work"), "next")
        XCTAssertEqual(report("ne"), "next")          // ambiguous word is a filter; default runs
        XCTAssertEqual(report("+home list"), "list")
        XCTAssertNil(report("1 information"))
        XCTAssertNil(report("burndown"))
        XCTAssertNil(report("timesheet"))             // a report, but not a column report
        XCTAssertNil(report("1 done"))
    }

    func testParseAndOrderUUIDs() throws {
        let a = "598b5414-e410-49f4-8376-014443da82b2"
        let b = "D8082A49-32B7-4FE7-BBE4-A9AA8FF3EED6"
        let listing = "\n\(b)\n\(a)\n\nSync required.\n"
        let uuids = ReportQuery.parseUUIDs(listing)
        XCTAssertEqual(uuids, [b.lowercased(), a])

        let items = try TaskItem.decodeExport(TaskItemTests().sample)
        XCTAssertEqual(ReportQuery.ordered(items, by: uuids).map(\.number), [0, 3])
        XCTAssertEqual(ReportQuery.exportArguments(uuids: [a]), [a, "export"])
    }
}

final class FilterPinsTests: XCTestCase {
    private func pins(_ sources: String...) -> FilterPins {
        FilterPins(sources: sources.map(ShellTokenizer.tokenize))
    }

    func testContextReportAndTypedFilter() {
        let p = pins("project:work", "status:pending -WAITING project.not:fact limit:page", "+finance pri:H")
        XCTAssertEqual(p, FilterPins(project: "work", priority: "H", tags: ["finance"], projectExclusions: ["not:fact"]))
    }

    func testAbbreviationsAndModifiers() {
        XCTAssertEqual(pins("pro:work").project, "work")
        XCTAssertEqual(pins("proj.is:work").project, "work")
        XCTAssertEqual(pins("project=work").project, "work")
        XCTAssertEqual(pins("priority.equals:M").priority, "M")
        // "pr" is ambiguous; .not and .has don't pin; an empty value means "no project".
        XCTAssertNil(pins("pr:work").project)
        XCTAssertNil(pins("project.not:work").project)
        XCTAssertNil(pins("project.has:wor").project)
        XCTAssertNil(pins("project:").project)
        XCTAssertNil(pins("due:tomorrow description:pro").project)
        XCTAssertEqual(pins("-home +work").tags, ["work"])
        XCTAssertEqual(pins("rc.context=none +x").tags, ["x"])
    }

    func testOperatorsPinNothingInTheirSource() {
        XCTAssertEqual(pins("project:a or project:b"), FilterPins())
        XCTAssertEqual(pins("(project:a +x)"), FilterPins())
        XCTAssertEqual(pins("!+x"), FilterPins())
        XCTAssertEqual(pins("not +x"), FilterPins())
        // Sources are ANDed, so the plain one still pins.
        XCTAssertEqual(pins("project:a or +x", "project:work"), FilterPins(project: "work"))
        XCTAssertEqual(pins("project:a and +x").project, "a")
    }

    func testProjectExclusions() {
        let p = pins("project.not:Hom project.isnt:work", "project.hasnt:tmp")
        XCTAssertTrue(p.excludes(project: "Homework"))
        XCTAssertTrue(p.excludes(project: "Home.Garden"))
        XCTAssertTrue(p.excludes(project: "work"))
        XCTAssertFalse(p.excludes(project: "work.infra"))
        XCTAssertTrue(p.excludes(project: "a.tmp.b"))
        XCTAssertFalse(p.excludes(project: "meadow"))
        // Only guaranteed exclusions: not inside an or.
        XCTAssertFalse(pins("project.not:fact or +x").excludes(project: "fact"))
    }

    func testConflictingValuesPinNeither() {
        XCTAssertNil(pins("project:work", "project:home").project)
        // Both are prefix matches, so the narrower one holds (the context plus a subproject).
        XCTAssertEqual(pins("project:work", "project:work.infra").project, "work.infra")
        XCTAssertEqual(pins("project:work", "project.is:work").project, "work")
    }

    func testShownBadges() {
        let p = FilterPins(project: "work", priority: "H", tags: ["finance"])
        XCTAssertNil(p.shownProject("work"))
        XCTAssertEqual(p.shownProject("work.infra"), "infra")
        // project:work also matches workshop, which isn't a subproject.
        XCTAssertEqual(p.shownProject("workshop"), "workshop")
        XCTAssertNil(p.shownProject(nil))
        XCTAssertEqual(FilterPins().shownProject("work.infra"), "work.infra")
        XCTAssertNil(p.shownPriority("H"))
        XCTAssertEqual(p.shownPriority("L"), "L")
        XCTAssertEqual(p.shownTags(["review", "finance", "a"]), ["a", "review"])
    }
}

final class ListingViewTests: XCTestCase {
    func testSplitsTheTypedProject() {
        let view = ListingView(report: "next", words: ["+finance", "pro:work.infra", "rc.verbose=0"])
        XCTAssertEqual(view.project, "work.infra")
        XCTAssertEqual(view.otherWords, ["+finance", "rc.verbose=0"])
        XCTAssertEqual(view.filterText, "+finance")
        XCTAssertEqual(view.tokens, ["+finance", "rc.verbose=0", "project:work.infra", "next"])
    }

    func testMenusChangeOnlyTheirPart() {
        let view = ListingView(report: "next", words: ["+finance", "project:work"])
        XCTAssertEqual(view.with(report: "ready").tokens, ["+finance", "project:work", "ready"])
        XCTAssertEqual(view.with(project: "home").tokens, ["+finance", "project:home", "next"])
        XCTAssertEqual(view.with(project: nil).tokens, ["+finance", "next"])
    }

    func testClearKeepsReportProjectAndOverrides() {
        let view = ListingView(report: "list", words: ["+finance", "milk", "pro:work", "rc.verbose=0"])
        XCTAssertEqual(view.cleared.tokens, ["rc.verbose=0", "project:work", "list"])
        XCTAssertEqual(view.cleared.filterText, "")
        // Other project terms are shown as filter text, so they go too.
        XCTAssertEqual(ListingView(report: "next", words: ["project.not:fact", "+x"]).cleared.tokens, ["next"])
        let grouped = ListingView(report: "next", words: ["(project:a", "or", "+x)", "rc.context=none"])
        XCTAssertEqual(grouped.cleared.tokens, ["rc.context=none", "next"])
    }

    func testOtherProjectTermsAreReplacedWhenPicking() {
        let view = ListingView(report: "next", words: ["project.not:fact", "+x"])
        XCTAssertNil(view.project)
        XCTAssertEqual(view.filterText, "project.not:fact +x")
        XCTAssertEqual(view.with(project: "work").tokens, ["+x", "project:work", "next"])
        XCTAssertNil(ListingView(report: "next", words: ["project:a", "project:b"]).project)
    }

    func testOperatorsAreReplacedWholeByAProject() {
        let view = ListingView(report: "next", words: ["(project:a", "or", "+x)", "rc.context=none"])
        XCTAssertNil(view.project)
        XCTAssertEqual(view.with(project: "b").tokens, ["rc.context=none", "project:b", "next"])
        XCTAssertEqual(view.with(report: "all").tokens, ["(project:a", "or", "+x)", "rc.context=none", "all"])
    }

    func testListableReports() {
        let config = ["report.next.columns": "id", "report.ls.columns": "id", "report.facts.columns": "id",
                      "report.next.filter": "x", "report.burndown.daily.description": "graph"]
        let reports = ListingView.listableReports(config: config)
        XCTAssertEqual(reports.main, ["facts", "next"])
        XCTAssertEqual(reports.variants, ["ls"])
    }

    func testProjectTree() {
        let tree = ProjectNode.tree(["work.infra.db", "home", "work"])
        XCTAssertEqual(tree.map(\.name), ["home", "work"])
        XCTAssertEqual(tree[1].children.map(\.name), ["work.infra"])
        XCTAssertEqual(tree[1].children[0].children.map(\.label), ["db"])
        // Under the work context only work's insides, as the top level.
        let pinned = ProjectNode.tree(["personal", "work", "work.infra", "work.web"], under: "work")
        XCTAssertEqual(pinned.map(\.name), ["work.infra", "work.web"])
        XCTAssertEqual(ProjectNode.tree(["work", "workshop"], under: "work").map(\.name), ["work", "workshop"])
        XCTAssertEqual(ProjectNode.tree(["work.infra.db", "work.web"], under: "work.infra").map(\.name), ["work.infra.db"])
    }
}

final class ListLandingTests: XCTestCase {
    let catalog = CommandCatalog.fallback
    let a = "aaaaaaaa-0000-4000-8000-000000000001"
    let b = "bbbbbbbb-0000-4000-8000-000000000002"
    let c = "cccccccc-0000-4000-8000-000000000003"
    let d = "dddddddd-0000-4000-8000-000000000004"

    private func rows() throws -> [TaskItem] {
        let json = [a, b, c].enumerated().map { #"{"id":\#($0.offset + 1),"uuid":"\#($0.element)","description":"x"}"# }
        return try TaskItem.decodeExport("[" + json.joined(separator: ",") + "]")
    }

    private func intent(_ line: String, current: String? = "next") throws -> ListLanding {
        ListLanding.intent(for: ParsedCommand.parse(line, catalog: catalog), catalog: catalog,
                           current: current.map { ParsedCommand.parse($0, catalog: catalog) }, rows: try rows())
    }

    func testIntent() throws {
        XCTAssertEqual(try intent("2 done"), .tasks([b]))
        XCTAssertEqual(try intent("3,1 modify due:tomorrow"), .tasks([a, c]))
        XCTAssertEqual(try intent("2-3 start"), .tasks([b, c]))
        XCTAssertEqual(try intent("bbbbbbbb done"), .tasks([b]))
        XCTAssertEqual(try intent("\(c) annotate hi"), .tasks([c]))
        // Not only ids, or none of them listed: the selection stays.
        XCTAssertEqual(try intent("2 +home done"), .keep)
        XCTAssertEqual(try intent("9 done"), .keep)
        XCTAssertEqual(try intent("add Buy milk"), .newTask)
        XCTAssertEqual(try intent("1 duplicate"), .newTask)
        XCTAssertEqual(try intent("list"), .top)
        XCTAssertEqual(try intent("project:work"), .top)
        XCTAssertEqual(try intent("next"), .keep)
        XCTAssertEqual(try intent("sync"), .keep)
        XCTAssertEqual(try intent("show"), .keep)
    }

    func testResolve() {
        let old = [a, b, c]
        XCTAssertEqual(ListLanding.tasks([b]).resolve(oldRows: old, newRows: [a, b, c], selected: a), b)
        // Done: the next row takes its place; the last row's place goes to the one before.
        XCTAssertEqual(ListLanding.tasks([b]).resolve(oldRows: old, newRows: [a, c], selected: b), c)
        XCTAssertEqual(ListLanding.tasks([c]).resolve(oldRows: old, newRows: [a, b], selected: c), b)
        XCTAssertEqual(ListLanding.tasks([a, b]).resolve(oldRows: old, newRows: [c], selected: a), c)
        XCTAssertEqual(ListLanding.newTask.resolve(oldRows: old, newRows: [a, d, b, c], selected: a), d)
        XCTAssertEqual(ListLanding.newTask.resolve(oldRows: old, newRows: old, selected: c), c)
        XCTAssertEqual(ListLanding.top.resolve(oldRows: old, newRows: [c, a], selected: a), c)
        XCTAssertEqual(ListLanding.keep.resolve(oldRows: old, newRows: [c, b, a], selected: b), b)
        XCTAssertEqual(ListLanding.keep.resolve(oldRows: old, newRows: [a, c], selected: b), c)
        XCTAssertEqual(ListLanding.keep.resolve(oldRows: [], newRows: old, selected: nil), a)
        XCTAssertEqual(ListLanding.keep.resolve(oldRows: old, newRows: [d], selected: b), d)
        XCTAssertNil(ListLanding.top.resolve(oldRows: old, newRows: [], selected: a))
    }
}

final class SelectionTargetTests: XCTestCase {
    let catalog = CommandCatalog.fallback
    let uuid = "bbbbbbbb-0000-4000-8000-000000000002"

    private func targeted(_ line: String) -> [String]? {
        let parsed = ParsedCommand.parse(line, catalog: catalog)
        guard SelectionTarget.wantsTarget(parsed) else { return nil }
        return SelectionTarget.targeting(parsed, uuid: uuid).tokens
    }

    func testBareCommandsTakeTheSelection() {
        XCTAssertEqual(targeted("done"), [uuid, "done"])
        XCTAssertEqual(targeted("task rm"), [uuid, "rm"])
        XCTAssertEqual(targeted("info"), [uuid, "info"])
        XCTAssertEqual(targeted("modify due:fri +x"), [uuid, "modify", "due:fri", "+x"])
        XCTAssertEqual(targeted("rc.bulk=0 annotate hi"), ["rc.bulk=0", uuid, "annotate", "hi"])
        let parsed = SelectionTarget.targeting(ParsedCommand.parse("modify +x", catalog: catalog), uuid: uuid)
        XCTAssertEqual(parsed.filter, [uuid])
        XCTAssertEqual(parsed.arguments, ["+x"])
        XCTAssertEqual(parsed.command?.name, "modify")
    }

    func testNamedTasksAndOtherCommandsRunAsTyped() {
        for line in ["5 done", "+x done", "project:work modify +y", "add x", "log x", "undo", "next", "sync", "count", ""] {
            XCTAssertNil(targeted(line), line)
        }
    }
}

final class CommandPromptTests: XCTestCase {
    func testPromptIsStrippedFromTheLine() {
        XCTAssertEqual(CommandPrompt.line(fromField: ":next"), "next")
        XCTAssertEqual(CommandPrompt.line(fromField: "::5 done"), "5 done")
        XCTAssertEqual(CommandPrompt.line(fromField: ":"), "")
        XCTAssertEqual(CommandPrompt.line(fromField: "next"), "next")
        // Only leading colons: taskwarrior's own stay.
        XCTAssertEqual(CommandPrompt.line(fromField: ":modify due:fri"), "modify due:fri")
    }

    func testFieldShowsThePrompt() {
        XCTAssertEqual(CommandPrompt.field(for: ""), ":")
        XCTAssertEqual(CommandPrompt.line(fromField: CommandPrompt.field(for: "add x")), "add x")
    }
}

final class RowKeyTests: XCTestCase {
    private func task(status: String = "pending", priority: String? = nil, start: Bool = false) throws -> TaskItem {
        var fields = ["\"uuid\":\"598b5414-e410-49f4-8376-014443da82b2\"", "\"status\":\"\(status)\""]
        if let priority { fields.append("\"priority\":\"\(priority)\"") }
        if start { fields.append("\"start\":\"20261013T080000Z\"") }
        return try TaskItem.decodeExport("[{" + fields.joined(separator: ",") + "}]")[0]
    }

    func testDoneAndStartStop() throws {
        XCTAssertEqual(RowKey.command(for: "d", on: try task()), "done")
        XCTAssertEqual(RowKey.command(for: " ", on: try task()), "done")
        XCTAssertEqual(RowKey.command(for: "d", on: try task(status: "waiting")), "done")
        XCTAssertEqual(RowKey.command(for: "s", on: try task()), "start")
        XCTAssertEqual(RowKey.command(for: "s", on: try task(start: true)), "stop")
    }

    func testPriority() throws {
        XCTAssertEqual(RowKey.command(for: "h", on: try task()), "modify priority:H")
        XCTAssertEqual(RowKey.command(for: "m", on: try task(priority: "H")), "modify priority:M")
        XCTAssertEqual(RowKey.command(for: "l", on: try task(priority: "M")), "modify priority:L")
        XCTAssertEqual(RowKey.command(for: "n", on: try task(priority: "L")), "modify priority:")
        // Already so: nothing runs, rather than a toggle.
        XCTAssertNil(RowKey.command(for: "h", on: try task(priority: "H")))
        XCTAssertNil(RowKey.command(for: "n", on: try task()))
    }

    func testOnlyPendingTasksAndKnownKeys() throws {
        for status in ["completed", "deleted"] {
            for key in RowKey.keys { XCTAssertNil(RowKey.command(for: key, on: try task(status: status))) }
        }
        XCTAssertNil(RowKey.command(for: "x", on: try task()))
        XCTAssertNil(RowKey.command(for: "D", on: try task()))
    }
}

final class DescriptionLinesTests: XCTestCase {
    func testClamped() {
        XCTAssertEqual(DescriptionLines.clamped(0), 1)   // an unset preference
        XCTAssertEqual(DescriptionLines.clamped(3), 3)
        XCTAssertEqual(DescriptionLines.clamped(9), 5)
    }

    func testSplitsAfterTheLastWordThatFits() throws {
        let text = "Renew the certificate before the old one expires and tell the team which hosts changed"
        let split = try XCTUnwrap(DescriptionLines.splitFirstLine(of: text, width: 200, fontSize: 13))
        // Nothing lost, and the break is between words.
        XCTAssertEqual(split.first + " " + split.rest, text)
        XCTAssertGreaterThan(split.first.split(separator: " ").count, 1)
        // A wider line takes more of it.
        let wider = try XCTUnwrap(DescriptionLines.splitFirstLine(of: text, width: 400, fontSize: 13))
        XCTAssertGreaterThan(wider.first.count, split.first.count)
    }

    func testNoSplit() {
        XCTAssertNil(DescriptionLines.splitFirstLine(of: "Buy milk", width: 400, fontSize: 13))
        XCTAssertNil(DescriptionLines.splitFirstLine(of: "Buy milk and eggs", width: 0, fontSize: 13))
        // Not even the first word fits: left to wrap in its own column.
        XCTAssertNil(DescriptionLines.splitFirstLine(of: "Supercalifragilisticexpialidocious and more", width: 40, fontSize: 13))
    }
}
