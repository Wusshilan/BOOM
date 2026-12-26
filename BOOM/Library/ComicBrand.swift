import Foundation

struct ComicBrand {
    let id: String
    let name: String

    static func find(for info: BookInfo) -> Self? {
        info.firstPublication.flatMap { find($0) }
    }

    static func find(_ name: String) -> Self? { byName[normalized(name)] }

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

    private static let byName: [String: ComicBrand] = {
        let entries: [(String, [String])] = [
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
        ]
        var brands: [String: ComicBrand] = [:]
        for (id, names) in entries {
            guard let displayName = names.first else { continue }
            let brand = ComicBrand(id: id, name: displayName)
            for name in names {
                brands[normalized(name)] = brand
            }
        }
        return brands
    }()
}
