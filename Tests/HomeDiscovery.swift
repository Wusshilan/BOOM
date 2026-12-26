// swiftc -parse-as-library BOOM/Library/{Models,ReadingSuggestions}.swift Tests/HomeDiscovery.swift -o /tmp/boom-home-test && /tmp/boom-home-test
import Foundation

@main
struct HomeDiscoveryTests {
    static func main() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let volume = Volume(url: URL(fileURLWithPath: "/test/东海篇 01.cbz"), count: 180)
        let book = Book(info: BookInfo(title: "海贼王", original: "ONE PIECE", author: "尾田荣一郎",
                                      firstPublication: "周刊少年 Jump"), volumes: [volume], added: now)
        for term in ["海贼", "one piece", "haizeiwang", "  HZW  ", "hǎi zéi wáng", "wt ryl", "zksnj", "donghaipian01"] {
            precondition(book.matches(BookSearch(term)), "Expected a match for \(term)")
        }
        precondition(!book.matches(BookSearch("huoying")))
        precondition(!book.matches(BookSearch("!!!")))
        precondition(BookSearch(" \t \n ").text.isEmpty)
        precondition(BookSearch("lv").matches("绿"))
        precondition(BookSearch("lǜ").matches("绿"))

        var recent = book
        recent.groups = ["冒险"]
        recent.volumes[0].lastRead = now
        let sameAuthor = Book(info: BookInfo(title: "短篇集", author: "尾田荣一郎"), volumes: [volume], added: now)
        let otherSameAuthor = Book(info: BookInfo(title: "作品集", author: "尾田荣一郎"), volumes: [volume], added: now.addingTimeInterval(-1))
        let sameGroup = Book(info: BookInfo(title: "冒险漫画"), volumes: [volume], groups: ["冒险"], added: now)
        let samePublication = Book(info: BookInfo(title: "新连载", firstPublication: "周刊少年 Jump"), volumes: [volume], added: now)
        let empty = Book(info: BookInfo(title: "空卷"), volumes: [], added: now)
        var finished = recent
        finished.id = UUID()
        finished.volumes[0].completed = true
        let suggestions = ReadingSuggestion.ranked(books: [sameAuthor, otherSameAuthor, sameGroup, samePublication, finished, empty], recent: [recent], now: now)
        precondition(suggestions.map(\.id) == [otherSameAuthor.id, sameGroup.id, samePublication.id, sameAuthor.id, finished.id])
        guard case .author("海贼王") = suggestions[0].reason,
              case .group("冒险") = suggestions[1].reason,
              case .publication("周刊少年 Jump") = suggestions[2].reason,
              case .reread = suggestions[4].reason else { preconditionFailure("Unexpected recommendation reasons") }
        precondition(ReadingSuggestion.ranked(books: [], recent: [], now: now).isEmpty)
        guard case .resume(1, "卷") = ReadingSuggestion.ranked(books: [recent], recent: [], now: now)[0].reason else {
            preconditionFailure("Expected a resume suggestion")
        }
        print("Search and home recommendations passed")
    }
}
