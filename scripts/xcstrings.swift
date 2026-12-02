// Compiles a String Catalog (.xcstrings) into <lang>.lproj/<Table>.strings and
// <Table>.stringsdict, as `xcstringstool compile` does, without Xcode: the
// Command Line Tools are enough. CI checks the result against Apple's tool.
//
//   swift scripts/xcstrings.swift Resources/Localizable.xcstrings <output dir>
//
// Supported: plain strings, plural variations, and substitutions (several
// plurals in one string). Device variations are not used and are refused.
import Foundation

struct Failure: Error, CustomStringConvertible { let description: String }

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write(Data("usage: swift xcstrings.swift <catalog.xcstrings> <output dir>\n".utf8))
    exit(2)
}
let catalogURL = URL(fileURLWithPath: args[1])
let outputURL = URL(fileURLWithPath: args[2])
let table = catalogURL.deletingPathExtension().lastPathComponent

func dictionary(_ value: Any?, _ context: String) throws -> [String: Any] {
    guard let dict = value as? [String: Any] else { throw Failure(description: "\(context): expected an object") }
    return dict
}

/// The value of a `{ "stringUnit": { "value": … } }` node.
func unitValue(_ node: Any?, _ context: String) throws -> String {
    let unit = try dictionary(try dictionary(node, context)["stringUnit"], context + ".stringUnit")
    guard let value = unit["value"] as? String else { throw Failure(description: "\(context): stringUnit without a value") }
    return value
}

/// `%lld`, `%1$lld`, `%@`… → "lld", "lld", "@": the value type a plural rule reads.
func valueType(in format: String) -> String? {
    let pattern = #"%(?:\d+\$)?([-+ 0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|L|z|t|j)?[dDiuUxXoOfeEgGcCsSp@])"#
    guard let regex = try? NSRegularExpression(pattern: pattern),
          let match = regex.firstMatch(in: format, range: NSRange(format.startIndex..., in: format)),
          let range = Range(match.range(at: 1), in: format) else { return nil }
    return String(format[range])
}

/// A plural rule for a .stringsdict, from `{ "one": {stringUnit}, "other": … }`.
func pluralRule(_ plural: [String: Any], valueType: String, context: String,
                transform: (String) -> String = { $0 }) throws -> [String: Any] {
    var rule: [String: Any] = ["NSStringFormatSpecTypeKey": "NSStringPluralRuleType",
                               "NSStringFormatValueTypeKey": valueType]
    for (category, node) in plural {
        rule[category] = transform(try unitValue(node, "\(context).\(category)"))
    }
    guard rule["other"] != nil else { throw Failure(description: "\(context): plural without an \"other\" form") }
    return rule
}

do {
    let catalog = try dictionary(try JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)), "catalog")
    let source = catalog["sourceLanguage"] as? String ?? "en"
    let strings = try dictionary(catalog["strings"], "strings")
    var plain: [String: [String: String]] = [:]       // language → key → value
    var plurals: [String: [String: Any]] = [:]        // language → key → stringsdict entry

    for (key, entryValue) in strings {
        let entry = try dictionary(entryValue, key)
        let translatable = entry["shouldTranslate"] as? Bool ?? true
        guard let localizations = entry["localizations"] as? [String: Any] else { continue }
        for (language, locValue) in localizations {
            if !translatable && language != source { continue }
            let context = "\(key) [\(language)]"
            let loc = try dictionary(locValue, context)
            if let variations = loc["variations"] as? [String: Any] {
                guard let plural = variations["plural"] as? [String: Any], variations.count == 1 else {
                    throw Failure(description: "\(context): only plural variations are supported")
                }
                let other = try unitValue(plural["other"], "\(context).other")
                guard let type = valueType(in: other) else {
                    throw Failure(description: "\(context): plural without a format specifier")
                }
                plurals[language, default: [:]][key] = [
                    "NSStringLocalizedFormatKey": "%#@value@",
                    "value": try pluralRule(plural, valueType: type, context: context),
                ]
            } else if let substitutions = loc["substitutions"] as? [String: Any] {
                var dict: [String: Any] = ["NSStringLocalizedFormatKey": try unitValue(loc, context)]
                for (name, subValue) in substitutions {
                    let sub = try dictionary(subValue, "\(context).\(name)")
                    guard let argNum = sub["argNum"] as? Int, let type = sub["formatSpecifier"] as? String,
                          let variations = sub["variations"] as? [String: Any],
                          let plural = variations["plural"] as? [String: Any] else {
                        throw Failure(description: "\(context).\(name): substitution needs argNum, formatSpecifier and plural variations")
                    }
                    dict[name] = try pluralRule(plural, valueType: type, context: "\(context).\(name)") {
                        $0.replacingOccurrences(of: "%arg", with: "%\(argNum)$\(type)")
                    }
                }
                plurals[language, default: [:]][key] = dict
            } else if loc["stringUnit"] != nil {
                plain[language, default: [:]][key] = try unitValue(loc, context)
            } else {
                throw Failure(description: "\(context): nothing to compile")
            }
        }
    }

    // Same files as xcstringstool: a .strings where a language has plain strings,
    // a .stringsdict where it has plurals; the source language only for what it overrides.
    for language in Set(plain.keys).union(plurals.keys).sorted() {
        let folder = outputURL.appendingPathComponent("\(language).lproj", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let entries = plain[language] {
            let data = try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
            try data.write(to: folder.appendingPathComponent("\(table).strings"))
        }
        if let entries = plurals[language] {
            let data = try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
            try data.write(to: folder.appendingPathComponent("\(table).stringsdict"))
        }
    }
} catch {
    FileHandle.standardError.write(Data("xcstrings: \(error)\n".utf8))
    exit(1)
}
