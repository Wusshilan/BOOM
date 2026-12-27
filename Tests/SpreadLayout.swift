// swiftc -parse-as-library BOOM/Library/Models.swift Tests/SpreadLayout.swift -o /tmp/boom-spread-test && /tmp/boom-spread-test
import Foundation

@main
struct SpreadLayoutTests {
    static func main() {
        let volume = Volume(url: URL(fileURLWithPath: "/test.cbz"), count: 8)
        let wide = DisplayMode.automatic.resolved(isLandscape: true)
        let tall = DisplayMode.automatic.resolved(isLandscape: false)
        precondition(volume.pages(at: 0, mode: wide) == [0])
        precondition(volume.pages(at: 4, mode: wide) == [3, 4])
        precondition(volume.pages(at: 4, mode: tall) == [4])
        precondition(volume.pages(at: 4, mode: wide, landscape: [4]) == [4])
        for mode in DisplayMode.allCases where mode != .automatic {
            precondition(mode.resolved(isLandscape: true) == mode)
            precondition(mode.resolved(isLandscape: false) == mode)
        }
        var checks = 0
        for size in 1...10 {
            var volume = Volume(url: URL(fileURLWithPath: "/example"), count: size)
            for mask in 0..<(1 << size) {
                let wide = IndexSet((0..<size).filter { mask & (1 << $0) != 0 })
                for cover in [true, false] {
                    volume.separateCover = cover
                    var cursor = 0
                    var spreads: [[Int]] = []
                    while cursor < size {
                        let alone = (cursor == 0 && cover) || wide.contains(cursor) ||
                            cursor + 1 == size || wide.contains(cursor + 1)
                        let expected = alone ? [cursor] : [cursor, cursor + 1]
                        spreads.append(expected)
                        cursor += expected.count
                    }
                    for expected in spreads.reversed() {
                        for page in expected {
                            let visible = volume.pages(at: page, mode: .spread, landscape: wide)
                            precondition(visible == expected, "Unexpected grouping at \(page) with \(wide)")
                            precondition(volume.pages(at: page, mode: .single, landscape: wide) == [page])
                            precondition(volume.pages(at: page, mode: .scrolling, landscape: wide) == [page])
                        }
                    }
                    checks += 1
                }
            }
        }
        print("Passed \(checks) combinations of landscape pages and cover settings.")
    }
}
