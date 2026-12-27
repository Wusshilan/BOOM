import Foundation

extension BookInfo {
    var publicationDisplayName: String? {
        guard let name = firstPublication?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, ComicBrand.findPublisher(name) == nil else { return nil }
        return name
    }
}

struct ComicBrand {
    let id: String
    let name: String
    let isPublisher: Bool

    static func find(for info: BookInfo) -> Self? {
        info.firstPublication.flatMap { findPublication($0) }
            ?? info.originalPublisher.flatMap { findPublisher($0) }
            ?? info.firstPublication.flatMap { findPublisher($0) }
            ?? findPublisher(info.publisher)
    }

    static func findPublisher(_ name: String) -> Self? { publishersByName[normalized(name)] }

    static func findPublication(_ name: String) -> Self? { publicationsByName[normalized(name)] }

    static func find(_ name: String) -> Self? {
        let key = normalized(name)
        return publicationsByName[key] ?? publishersByName[key]
    }

    var badgeText: String {
        switch id {
        case "kuaikan": "快看"
        case "bilibili_comics": "B 站"
        case "tencent_comics": "腾讯"
        case "webtoon": "WEBTOON"
        case "naver_webtoon": "NAVER"
        case "kakao_page": "KakaoP"
        case "kakao_webtoon": "KakaoW"
        case "lezhin": "Lezhin"
        case "weekly_young_jump": "YJ"
        case "bessatsu_shonen_magazine": "别册"
        case "weekly_shonen_champion": "Champion"
        default: name
        }
    }

    private static func normalized(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping
            .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .filter { !$0.isWhitespace }
    }

    private static let publishersByName = index([
        ("marvel", ["Marvel Comics", "Marvel", "漫威", "漫威漫画", "漫威漫畫", "Marvel Comics Group", "Marvel Entertainment"]),
        ("dc", ["DC Comics", "DC", "DC漫画", "DC漫畫", "DC Entertainment"]),
        ("image_comics", ["Image Comics", "Image漫画", "Image漫畫"]),
        ("dark_horse", ["Dark Horse Comics", "Dark Horse", "黑马漫画", "黑馬漫畫"]),
        ("shueisha", ["集英社", "Shueisha", "株式会社集英社", "Shūeisha"]),
        ("kodansha", ["讲谈社", "講談社", "Kodansha", "Kōdansha", "株式会社講談社"]),
        ("shogakukan", ["小学馆", "小学館", "小學館", "Shogakukan", "Shōgakukan", "株式会社小学館"]),
        ("tong_li", ["东立出版社", "東立出版社", "东立", "東立", "東立出版社有限公司", "Tong Li Publishing", "Tong Li Publishing Co., Ltd."]),
    ], isPublisher: true)

    private static let publicationsByName = index([
            ("weekly_shonen_jump", ["周刊少年 Jump", "週刊少年ジャンプ", "週刊少年Jump", "Weekly Shonen Jump", "Weekly Shōnen Jump",
                "Jump少年周刊", "少年Jump周刊", "少年Jump週刊", "周刊少年ジャンプ", "Weekly Shounen Jump", "Shuukan Shounen Jump",
                "Shuukan Shounen Jump (Shueisha)", "Shounen Jump (Weekly)"]),
            ("shonen_jump_plus", ["少年 Jump＋", "少年ジャンプ＋", "Shonen Jump+", "Shōnen Jump+", "Jump+", "少年Jump Plus",
                "Shonen Jump Plus", "Shounen Jump+"]),
            ("weekly_shonen_magazine", ["周刊少年 Magazine", "週刊少年マガジン", "週刊少年Magazine", "Weekly Shonen Magazine",
                "Weekly Shōnen Magazine", "周刊少年マガジン", "Weekly Shounen Magazine", "Shuukan Shounen Magazine",
                "Shuukan Shounen Magazine (Kodansha)"]),
            ("weekly_shonen_sunday", ["周刊少年 Sunday", "週刊少年サンデー", "週刊少年Sunday", "Weekly Shonen Sunday",
                "Weekly Shōnen Sunday", "周刊少年サンデー", "Weekly Shounen Sunday", "Shuukan Shounen Sunday",
                "Shuukan Shounen Sunday (Shogakukan)", "Shounen Sunday (Weekly)"]),
            ("jump_sq", ["Jump SQ.", "ジャンプSQ.", "ジャンプスクエア", "Jump Square", "Jump SQ"]),
            ("weekly_young_jump", ["周刊 Young Jump", "週刊ヤングジャンプ", "週刊Young Jump", "Weekly Young Jump", "Young Jump"]),
            ("bessatsu_shonen_magazine", ["别册少年 Magazine", "別冊少年マガジン", "別冊少年Magazine", "Bessatsu Shonen Magazine", "Bessatsu Shōnen Magazine", "Bessatsu Shounen Magazine"]),
            ("weekly_shonen_champion", ["周刊少年 Champion", "週刊少年チャンピオン", "週刊少年Champion", "Weekly Shonen Champion", "Weekly Shōnen Champion"]),
            ("kuaikan", ["快看漫画", "快看漫畫", "快看", "Kuaikan Manhua", "Kuaikan Manhua App"]),
            ("bilibili_comics", ["哔哩哔哩漫画", "嗶哩嗶哩漫畫", "Bilibili Comics", "B站漫画"]),
            ("tencent_comics", ["腾讯动漫", "騰訊動漫", "Tencent Comics", "Tencent Animation", "Tencent Animation & Comics", "AC.QQ"]),
            ("webtoon", ["WEBTOON", "LINE WEBTOON"]),
            ("kakao_page", ["KakaoPage", "카카오페이지"]),
            ("kakao_webtoon", ["Kakao Webtoon", "카카오웹툰"]),
            ("lezhin", ["Lezhin Comics", "레진코믹스", "Lezhin"]),
            ("naver_webtoon", ["NAVER WEBTOON", "네이버웹툰"]),
    ], isPublisher: false)

    private static func index(_ entries: [(String, [String])], isPublisher: Bool) -> [String: ComicBrand] {
        var brands: [String: ComicBrand] = [:]
        for (id, names) in entries {
            guard let displayName = names.first else { continue }
            let brand = ComicBrand(id: id, name: displayName, isPublisher: isPublisher)
            for name in names {
                brands[normalized(name)] = brand
            }
        }
        return brands
    }
}
