import CoreText
import Foundation

/// "Max Lines per Task": how many lines a description may take in the list (taskchamp's setting
/// of the same name). Short descriptions stay one line; only long ones make their row taller.
public enum DescriptionLines {
    public static let range = 1 ... 5
    public static let defaultValue = 1

    public static func clamped(_ lines: Int) -> Int {
        min(max(lines, range.lowerBound), range.upperBound)
    }

    /// Splits `text` after the last word that fits in `width` in the system font, as SwiftUI would
    /// wrap it, so the first line can end beside the row's badges and the rest run on below them.
    /// Nil when it fits whole, or when not even its first word fits; then the description wraps
    /// in its own column.
    public static func splitFirstLine(of text: String, width: Double, fontSize: Double) -> (first: String, rest: String)? {
        guard width > 0, let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil) else { return nil }
        let string = text as NSString
        let attributed = NSAttributedString(string: text,
                                            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let count = CTTypesetterSuggestLineBreak(typesetter, 0, width)
        guard count > 0, count < string.length else { return nil }
        // Core Text breaks inside the first word when it alone is too wide.
        let firstSpace = string.rangeOfCharacter(from: .whitespaces).location
        guard firstSpace != NSNotFound, count > firstSpace else { return nil }
        let first = string.substring(to: count).trimmingCharacters(in: .whitespaces)
        let rest = string.substring(from: count).trimmingCharacters(in: .whitespaces)
        guard !first.isEmpty, !rest.isEmpty else { return nil }
        return (first, rest)
    }
}
