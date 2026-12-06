import AppKit
import Contacts

/// Names on this Mac that the dictionary doesn't know, used like custom words: a name misheard
/// or miswritten ("Tailskale", "mimestream") is written as it is spelt. The apps installed (Mimestream, Raycast)
/// on by default; the people and companies in Contacts once allowed. Names that are ordinary
/// words (Mail, Notes, Marc) stay out, so nothing common is ever "corrected" into a name.
enum KnownNames {
    static var apps: Bool {
        get { UserDefaults.standard.object(forKey: "appNames") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "appNames")
            load()
        }
    }

    static var contacts: Bool {
        get { UserDefaults.standard.bool(forKey: "contactNames") && contactsAllowed }
        set {
            UserDefaults.standard.set(newValue, forKey: "contactNames")
            load()
        }
    }

    static var contactsAllowed: Bool { CNContactStore.authorizationStatus(for: .contacts) == .authorized }
    static var contactsDenied: Bool {
        [.denied, .restricted].contains(CNContactStore.authorizationStatus(for: .contacts))
    }

    /// Asks macOS for Contacts the first time; true once allowed.
    static func requestContacts() async -> Bool {
        (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
    }

    /// The names in use now.
    private(set) static var names: [String] = []

    /// At launch, and when a source is turned on or off: read off the main thread.
    static func load() {
        let (apps, contacts) = (self.apps, self.contacts)
        Task {
            let found = await Task.detached { (apps ? scanApps() : []) + (contacts ? scanContacts() : []) }.value
            names = Array(Set(found.filter { !TextPolish.isWord($0) })).sorted()
            Log.write("known names: \(names.count) as custom words")        }
    }

    /// One to three words of letters: "Audio Hijack", not "Alerte sur les sites GenAI" or "Foo (Beta)".
    nonisolated static func plain(_ name: String) -> Bool {
        (1...3).contains(name.split(separator: " ").count)
            && name.allSatisfy { $0.isLetter || $0 == " " || $0 == "-" || $0 == "'" || $0 == "’" }
    }

    /// A name typed in capitals on a card ("DUPONT", "JEAN-PIERRE") is written the usual way, or
    /// a "Dupont" heard right would be shouted; an acronym ("SNCF", "IBM") stays as it is.
    nonisolated static func normalised(_ name: String) -> String {
        let letters = name.filter(\.isLetter)
        guard letters.count >= 5, letters.allSatisfy(\.isUppercase) else { return name }
        return name.capitalized
    }

    private nonisolated static func scanApps() -> [String] {
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                       "/System/Applications/Utilities", URL.homeDirectory.appending(path: "Applications").path]
        return folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map {
                FileManager.default.displayName(atPath: folder + "/" + $0).replacing(/\.app$/, with: "")
            }
        }
        .filter(plain)
    }

    private nonisolated static func scanContacts() -> [String] {
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey] as [CNKeyDescriptor]
        var names: [String] = []
        try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
            names += [contact.givenName, contact.familyName, contact.organizationName]
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && plain($0) }
                .map(normalised)
        }
        return names
    }
}
