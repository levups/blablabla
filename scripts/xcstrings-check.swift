// Checks that two compiled outputs of a String Catalog say the same thing:
// for every language and key, the same string, and for plurals the same text
// for a spread of numbers in that language. CI runs it on Apple's
// `xcstringstool compile` output against scripts/xcstrings.swift's.
//
//   swift scripts/xcstrings-check.swift <catalog.xcstrings> <dir A> [<dir B>]
//
// With a single directory it prints a sample instead, to look at by eye.
import Foundation

let args = CommandLine.arguments
guard args.count == 3 || args.count == 4 else {
    FileHandle.standardError.write(Data("usage: swift xcstrings-check.swift <catalog> <dir A> [<dir B>]\n".utf8))
    exit(2)
}
let catalogURL = URL(fileURLWithPath: args[1])
let table = catalogURL.deletingPathExtension().lastPathComponent
let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as! [String: Any]
let strings = catalog["strings"] as! [String: Any]
let languages = Set(strings.values.flatMap { (($0 as! [String: Any])["localizations"] as? [String: Any])?.keys ?? [:].keys }).sorted()

/// The arguments a key's format takes: numbers for integer specifiers, a word for %@.
func arguments(for key: String, number: Int) -> [CVarArg] {
    let regex = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(?:ll|l|h)?([dDiuU@f])"#)
    return regex.matches(in: key, range: NSRange(key.startIndex..., in: key)).map { match in
        switch key[Range(match.range(at: 1), in: key)!] {
        case "@": "Inbox" as NSString
        case "f": Double(number) + 0.5
        default: number
        }
    }
}

let numbers = [0, 1, 2, 3, 4, 5, 7, 11, 12, 21, 22, 25, 101, 102, 111, 1_000_000]

/// Every text a key produces in a language, from one compiled output.
func texts(_ dir: String, _ language: String, _ key: String) -> [String] {
    let lproj = (dir as NSString).appendingPathComponent("\(language).lproj")
    guard let bundle = Bundle(path: lproj) else { return ["<no \(language).lproj>"] }
    let missing = "\u{1}missing\u{1}"
    let format = bundle.localizedString(forKey: key, value: missing, table: table)
    if format == missing { return ["<missing>"] }
    let locale = Locale(identifier: language)
    guard key.contains("%") else { return [format] }
    return numbers.map { String(format: format, locale: locale, arguments: arguments(for: key, number: $0)) }
}

var differences = 0
for language in languages {
    for key in strings.keys.sorted() {
        let entry = strings[key] as! [String: Any]
        guard let locs = entry["localizations"] as? [String: Any], locs[language] != nil else { continue }
        let a = texts(args[2], language, key)
        if args.count == 4 {
            let b = texts(args[3], language, key)
            if a != b {
                differences += 1
                print("✗ [\(language)] \(key)\n    A: \(a.prefix(6))\n    B: \(b.prefix(6))")
            }
        } else if ["fr", "ru", "ar", "pl"].contains(language) && key.contains("%") {
            print("[\(language)] \(key): \(Array(a.prefix(6)))")
        }
    }
}
if args.count == 4 {
    print(differences == 0 ? "✓ \(table): same output for \(languages.count) languages" : "✗ \(table): \(differences) differences")
    exit(differences == 0 ? 0 : 1)
}
