// swiftc -parse-as-library -import-objc-header BOOM/Archive.h -larchive BOOM/Library/*.swift BOOM/Preferences.swift Tests/Onboarding.swift -o /tmp/boom-onboarding && /tmp/boom-onboarding
import AppKit

@main @MainActor
struct OnboardingTests {
    static func waitForScan(_ library: Library) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while library.busy {
            precondition(ContinuousClock.now < deadline, "Scan timed out")
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let comics = root.appending(path: "Comics", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: comics, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // Only the standalone test executable writes to this preferences domain.
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "librarySetupCompleted")
        defer {
            defaults.removeObject(forKey: "librarySetupCompleted")
            defaults.removeObject(forKey: "section")
        }
        var preferences: [String: Any] = ["defaultMode": "双页", "defaultDirection": "从右向左",
                                          "defaultSeparateCover": false]
        defaults.setVolatileDomain(preferences, forName: UserDefaults.argumentDomain)
        let manual = root.appending(path: "Manual")
        let first = Library(root: manual)
        first.prepareLibrary()
        precondition(first.panel?.isOnboarding == true)
        first.finishOnboarding()
        let skipped = Library(root: manual)
        skipped.prepareLibrary()
        precondition(skipped.panel == nil)

        defaults.removeObject(forKey: "librarySetupCompleted")
        let library = Library(root: manual)
        library.prepareLibrary()
        library.scan([comics])
        try await waitForScan(library)
        precondition(library.panel?.isOnboarding == true && library.message != nil)
        library.message = nil

        let page = comics.appending(path: "Example#000.png")
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8,
                                      samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        try bitmap.representation(using: .png, properties: [:])!.write(to: page)
        library.scan([page])
        library.cancelScan()
        precondition(!library.busy && library.panel?.isOnboarding == true)
        precondition(!defaults.bool(forKey: "librarySetupCompleted"))
        library.scan([page])
        try await waitForScan(library)
        precondition(library.libraryFolder == nil && defaults.bool(forKey: "librarySetupCompleted"))
        checkBook(library)
        var series = library.shelf.books[0]
        precondition(series.label(series.current) == "第 0 卷")
        let next = Volume(url: comics.appending(path: "Example#001.png"), count: 12)
        series.volumes.append(next)
        precondition(series.label(next) == "第 1 卷")
        series.volumes.removeFirst()
        precondition(series.label(next) == "第 1 卷")

        preferences["libraryFolder"] = comics.path
        defaults.setVolatileDomain(preferences, forName: UserDefaults.argumentDomain)
        let automatic = root.appending(path: "Automatic")
        for _ in 0..<2 {
            let launch = Library(root: automatic)
            launch.prepareLibrary()
            precondition(launch.busy && launch.panel == nil)
            try await waitForScan(launch)
            checkBook(launch)
        }
        print("Onboarding, manual import and library folder checks passed")
    }

    static func checkBook(_ library: Library) {
        precondition(library.shelf.books.count == 1 && library.panel?.isOnboarding != true)
        let book = library.shelf.books[0]
        precondition(book.volumes.count == 1 && book.mode == .spread && book.rightToLeft && !book.current.separateCover)
    }
}
