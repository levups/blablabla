# Blablabla

A macOS dictation app (Swift 6, SwiftPM, macOS 27). See README.md for building and releasing.

## Language

Everything written in this repository and on GitHub is in English: code, comments, UI source
strings, docs, README, CHANGELOG, commit messages, pull request and issue titles and bodies,
release notes.

- **UI strings**: English in the code (`Text("…")`, `String(localized: "…")` for AppKit menus,
  alerts, notices and any string that travels as a `String`). Translations go only in
  `Resources/Localizable.xcstrings` (Info.plist strings in `Resources/InfoPlist.xcstrings`).
- **Every new or changed UI string needs a value in every language** of
  `CFBundleLocalizations` in `Support/Info.plist` (the app speaks every language macOS
  offers), with the same format specifiers, and plural variations where a number is shown.
  Use macOS's own wording for standard terms (Settings, Quit, Accessibility…).
- **Every new or changed translation gets an independent review before it is committed**: a
  separate agent, given only the English source, where the string appears and the
  translations (not the reasoning behind them), back-translates each one and checks meaning,
  tone (the app says "you" informally in French; other languages follow macOS's usual
  register), macOS terminology, plural forms and format specifiers. Fix what it finds; list in
  the pull request what it still flags as uncertain.
- **Compiling the catalogs needs no Xcode**: `bundle.sh` runs `scripts/xcstrings.swift`; CI
  checks its output against Apple's `xcstringstool` with `scripts/xcstrings-check.swift`.
- **Stays as it is on purpose**: the dictation language logic (it defaults to the Mac's
  language), the French text-processing rules (`TextPolish`, the French words in `Inserter`)
  and their test fixtures with French dictated text.
