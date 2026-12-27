// swiftc -parse-as-library -import-objc-header BOOM/Archive.h -larchive BOOM/Library/*.swift BOOM/Preferences.swift Tests/IconPreferences.swift -o /tmp/boom-preferences && /tmp/boom-preferences
import AppKit

@main
struct IconPreferencesTests {
    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let samples = root.appending(path: "pages")
        try FileManager.default.createDirectory(at: samples, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        precondition(AppIcon.allCases == [.dots, .plain])
        for icon in AppIcon.allCases {
            let image = NSImage(contentsOfFile: "BOOM/\(icon.rawValue).icns")!
            let reps = image.representations
            precondition(reps.map(\.pixelsWide).sorted() == [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024])
            let rep = reps.first { $0.pixelsWide == 256 } as! NSBitmapImageRep
            let data = rep.representation(using: .png, properties: [:])!
            try data.write(to: samples.appending(path: icon.rawValue + ".png"))
        }

        // Override only this test process's preferences.
        let defaults = UserDefaults.standard
        defaults.setVolatileDomain(["startPage": "书库", "section": "首页", "idleMinutes": 10,
                                    "disableSearchHistory": true, "hideReaderControls": true,
                                    "defaultMode": "双页", "defaultDirection": "从右向左",
                                    "defaultSeparateCover": false], forName: UserDefaults.argumentDomain)
        let library = Library(root: root)
        precondition(library.tab == .books && Preferences.idleInterval == 600)
        library.query = "BOOM!"
        library.recordSearch()
        precondition(library.shelf.searches.isEmpty)

        var batch = ImportBatch()
        batch.items = [try Candidate(samples, group: "")]
        library.commit(batch, plan: .individual, title: "", destination: nil)
        let book = library.shelf.books[0]
        precondition(book.mode == .spread && book.rightToLeft && !book.current.separateCover)
        library.open(book.current)
        precondition(!library.controlsVisible)
        defaults.setVolatileDomain(["defaultMode": "单页", "defaultDirection": "自动",
                                    "idleMinutes": 0], forName: UserDefaults.argumentDomain)
        let reopened = Library(root: root)
        precondition(reopened.shelf.books[0].mode == .spread && Preferences.idleInterval == 300)
        var newBook = book
        Preferences.applyDefaults(to: &newBook, fileRTL: true)
        precondition(newBook.mode == .single && newBook.pageDirection == nil && newBook.readingDirection == .rightToLeft)
        for direction in PageDirection.allCases {
            defaults.setVolatileDomain(["defaultDirection": direction.rawValue], forName: UserDefaults.argumentDomain)
            Preferences.applyDefaults(to: &newBook, fileRTL: false)
            precondition(newBook.readingDirection == direction)
        }
        print("Icon and preference checks passed")
    }
}
