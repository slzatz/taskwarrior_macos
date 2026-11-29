/// The list's one-key actions on the selected task: Space and `d` done, `s` start / stop,
/// `h` `m` `l` a priority and `n` none. Each names the command `AppModel.perform` runs on
/// the task, so confirmation, logging and refresh are a typed line's. Deleting has no key on
/// purpose: it stays on the context menu and the command line.
public enum RowKey {
    public static let keys: [Character] = [" ", "d", "s", "h", "m", "l", "n"]

    /// The command for `key` on `task`, or nil when the key means nothing for it: a task that
    /// is completed or deleted, or a priority it already has (`n` clears, so keys don't toggle).
    public static func command(for key: Character, on task: TaskItem) -> String? {
        guard task.isPending else { return nil }
        switch key {
        case " ", "d":
            return "done"
        case "s":
            return task.isActive ? "stop" : "start"
        case "h", "m", "l", "n":
            let priority = key == "n" ? nil : key.uppercased()
            guard (task.priority ?? "") != (priority ?? "") else { return nil }
            return "modify priority:" + (priority ?? "")
        default:
            return nil
        }
    }
}
