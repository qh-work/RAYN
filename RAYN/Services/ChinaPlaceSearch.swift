import Foundation
#if os(tvOS)
import UIKit
#endif

/// Search the bundled administrative divisions before sending a place name
/// to the global geocoder. The index is built once, on the first search.
struct ChinaPlaceSearch: Sendable {
    static let bundled: ChinaPlaceSearch = {
        #if os(tvOS)
        let data = NSDataAsset(name: "ChinaPlaces")?.data
        #else
        let path = ProcessInfo.processInfo.environment["RAYN_TEST_CHINA_PLACES"]
            ?? "RAYN/Resources/Assets.xcassets/ChinaPlaces.dataset/ChinaPlaces.tsv"
        let data = try? Data(contentsOf: URL(fileURLWithPath: path))
        #endif
        return ChinaPlaceSearch(data: data ?? Data())
    }()

    private enum Level: Int { case city, district, town }

    private struct Place: Sendable {
        let id = UUID()
        let code, province, city, locality: String
        let latitude, longitude: Double

        var level: Level { code.utf8.count == 9 ? .town : (locality.isEmpty ? .city : .district) }
        var name: String { locality.isEmpty ? city : locality }
        var cityKey: String { province + city }
        var key: String { level == .city ? cityKey : code }
        var parent: String {
            switch level {
            case .city: province
            case .district: cityKey
            case .town: String(code.prefix(6))
            }
        }
    }

    /// All children share a label and the possible ways to qualify a search.
    /// A municipality may be both the province and the city.
    private struct Area: Sendable {
        let label: String
        var prefixes: Set<String>

        init(_ name: String, aliases: Set<String>, parent: Area? = nil) {
            prefixes = aliases
            guard let parent else { label = name; return }
            prefixes.formUnion(parent.prefixes)
            guard parent.label != name else { label = name; return }
            label = parent.label + " · " + name
            for prefix in parent.prefixes {
                for alias in aliases { prefixes.insert(prefix + alias) }
            }
        }
    }

    private var places: [Place] = []
    private var names: [String: [Int]] = [:]
    private var areas: [String: Area] = [:]
    private var children: [String: [Int]] = [:]
    private var provinces: [String: String] = [:]

    // Former names and alternate spellings refer to one specific division.
    // Always display the current name from the actual record.
    private static let alternateNames = [
        "320700": ["lyg"], "320707": ["赣榆县"], "320706": ["新浦区"],
        "320703012": ["徐圩新区"], "320722001": ["东海城区"],
        "341500": ["liuan"], "540100": ["lhasa"], "650100": ["urumqi"], "150100": ["hohhot"]
    ]

    init(data: Data) {
        guard let text = String(data: data, encoding: .utf8) else { return }
        var codes = Set<Substring>()
        var rows: [(Place, Set<String>)] = []
        var townParents = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 7,
                  fields[0].utf8.count == 6 || (fields[0].utf8.count == 9 && !fields[3].isEmpty),
                  fields[0].utf8.allSatisfy({ (48...57).contains($0) }),
                  !fields[1].isEmpty, !fields[2].isEmpty,
                  let lat = Double(fields[4]), (-90...90).contains(lat),
                  let lon = Double(fields[5]), (-180...180).contains(lon),
                  codes.insert(fields[0]).inserted else { continue }
            let place = Place(code: String(fields[0]), province: String(fields[1]), city: String(fields[2]),
                              locality: String(fields[3]), latitude: lat, longitude: lon)
            var aliases = Self.aliases(place.name, pinyin: String(fields[6]))
            aliases.formUnion(Self.alternateNames[place.code] ?? [])
            rows.append((place, aliases))
            if areas[place.province] == nil {
                let keys = Self.provinceAliases(place.province)
                areas[place.province] = Area(place.province, aliases: keys)
                for key in keys { provinces[key] = place.province }
            }
            if place.level == .city || areas[place.cityKey] == nil {
                let city = place.level == .city ? aliases : Self.aliases(place.city)
                areas[place.cityKey] = Area(place.city, aliases: city, parent: areas[place.province])
            }
            if place.level == .town { townParents.insert(place.parent) }
        }

        // Nine-digit town codes identify their parent district by the first
        // six digits. Resolve after loading so row order doesn't matter.
        for (place, aliases) in rows where place.level == .district && townParents.contains(place.code) {
            areas[place.code] = Area(place.name, aliases: aliases, parent: areas[place.cityKey])
        }
        for (place, aliases) in rows where areas[place.parent] != nil {
            for alias in aliases { names[alias, default: []].append(places.count) }
            names[place.code] = [places.count]
            children[place.parent, default: []].append(places.count)
            places.append(place)
        }
    }

    func search(_ query: String) -> [SavedLocation] {
        guard query.count <= 96 else { return [] }
        var key = Self.normalized(query)
        if key.hasPrefix("中国") { key.removeFirst(2) }
        if key.hasPrefix("cn"), key.dropFirst(2).allSatisfy(\.isNumber) { key.removeFirst(2) }
        guard key.count >= 2 else { return [] }

        var matches = lookup(key)
        if matches.isEmpty, let suffix = ["市辖区", "区县", "城区", "市区"].first(where: key.hasSuffix) {
            matches = lookup(String(key.dropLast(suffix.count))).filter { places[$0].level == .city }
        }
        if matches.isEmpty, let province = provinces[key] {
            // A province is a filter, never an arbitrary weather coordinate.
            return (children[province] ?? []).map(location)
        }
        if matches.isEmpty { return suggestions(for: key).map(location) }

        // A city opens its districts, a district its towns. Always list
        // direct matches first, including same-name places in other regions.
        matches.sort { places[$0].level.rawValue < places[$1].level.rawValue }
        let direct = Set(matches)
        var results = matches
        for index in matches where places[index].level == places[matches[0]].level {
            let nearby = children[places[index].key] ?? []
            results.append(contentsOf: nearby.filter { !direct.contains($0) })
        }
        return results.map(location)
    }

    private func lookup(_ key: String) -> [Int] {
        var matches = names[key] ?? []
        // Split only at real place-name boundaries. Removing every 市 or 区
        // from the query would change names such as 济南市市中区.
        for split in key.indices.dropFirst() {
            guard let candidates = names[String(key[split...])] else { continue }
            let prefix = String(key[..<split])
            for index in candidates where areas[places[index].parent]?.prefixes.contains(prefix) == true {
                if !matches.contains(index) { matches.append(index) }
            }
        }
        return matches
    }

    // A qualified partial address may narrow to a single street.
    // Avoid intercepting short international queries like Linz or Lima.
    private func suggestions(for key: String) -> [Int] {
        guard !key.allSatisfy(\.isNumber), key.count >= 5 || !key.allSatisfy(\.isASCII) else { return [] }
        var hits = Set<Int>()
        for split in key.indices {
            let scope = String(key[..<split])
            guard scope.isEmpty || areas.values.contains(where: { $0.prefixes.contains(scope) }) else { continue }
            let term = String(key[split...])
            for (alias, candidates) in names where alias.hasPrefix(term) {
                for index in candidates where scope.isEmpty || areas[places[index].parent]?.prefixes.contains(scope) == true {
                    hits.insert(index)
                }
            }
        }
        return Array(hits.sorted().prefix(40))
    }

    private func location(_ index: Int) -> SavedLocation {
        let place = places[index]
        let area = areas[place.parent]?.label ?? ""
        return SavedLocation(id: place.id, name: place.name, administrativeArea: area == place.name ? "" : area,
                             country: String(localized: "China"), countryCode: "CN",
                             latitude: place.latitude, longitude: place.longitude,
                             timezoneIdentifier: "Asia/Shanghai", isFavorite: false, administrativeCode: place.code)
    }

    /// Only a precise match can recover an older saved place. A nearby
    /// district may have a different issuing office and different hazards.
    func legacyCode(for location: SavedLocation) -> String? {
        places.first {
            $0.name == location.name && $0.latitude == location.latitude && $0.longitude == location.longitude
        }?.code
    }

    private static func simplified(_ text: String) -> String {
        text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
    }

    private static func normalized(_ query: String) -> String {
        let locale = Locale(identifier: "en_US_POSIX")
        let value = query.folding(options: [.caseInsensitive, .widthInsensitive], locale: locale)
            .replacingOccurrences(of: "u:", with: "v")
        // Keep ü separate from u, e.g. 吕梁 (lvliang) and 陆良 (luliang).
        let roman = value.map { "üǖǘǚǜ".contains($0) ? "v" : $0 }
        let plain = String(roman).folding(options: .diacriticInsensitive, locale: locale)
        return simplified(plain).filter { $0.isLetter || $0.isNumber }
    }

    private static let suffixes = [
        ("维吾尔自治区", ""), ("壮族自治区", ""), ("回族自治区", ""), ("自治区", ""),
        ("特别行政区", ""), ("自治州", "zizhizhou"), ("自治县", "zizhixian"), ("自治旗", "zizhiqi"),
        ("地区", "diqu"), ("新区", "xinqu"), ("林区", "linqu"), ("街道", "jiedao"),
        ("省", "sheng"), ("市", "shi"), ("县", "xian"), ("区", "qu"), ("旗", "qi"),
        ("盟", "meng"), ("镇", "zhen"), ("乡", "xiang")
    ]

    private static func provinceAliases(_ name: String) -> Set<String> {
        var result = aliases(name)
        guard let stem = result.min(by: { $0.count < $1.count }),
              let latin = stem.applyingTransform(.mandarinToLatin, reverse: false) else { return result }
        // Province names appear only as qualifiers in the data file.
        let roman = ["陕西": "shaanxi", "西藏": "xizang"][stem] ?? normalized(latin)
        result.insert(roman)
        if name.hasSuffix("省") { result.insert(roman + "sheng") }
        if stem == "西藏" { result.insert("tibet") }
        if stem == "内蒙古" { result.insert("innermongolia") }
        return result
    }

    private static func aliases(_ name: String, pinyin: String = "") -> Set<String> {
        // Normalize both sides. ICU also folds some official characters
        // like 乾 in 乾县 even when the input already uses simplified script.
        let key = simplified(name)
        var result: Set<String> = [key]
        if !pinyin.isEmpty { result.insert(pinyin) }
        if let (suffix, latin) = suffixes.first(where: { key.hasSuffix($0.0) }) {
            var short = String(key.dropLast(suffix.count))
            if suffix.hasPrefix("自治") && suffix != "自治区" {
                if short.count >= 2 { result.insert(short) }
                let stem = short.replacingOccurrences(
                    of: #"(?:达斡尔族|柯尔克孜|哈萨克族?|维吾尔族?|蒙古族?|朝鲜族|土家族|布依族|傈僳族|哈尼族|景颇族|仫佬族|毛南族|仡佬族|撒拉族|保安族|塔吉克|东乡族|鄂温克族|纳西族|裕固族|拉祜族|普米族|布朗族|锡伯族?|独龙族|门巴族|[满回藏羌彝苗侗壮白瑶黎畲傣佤水土各怒]族)+$"#,
                    with: "", options: .regularExpression)
                // In 东乡族自治县 and 鄂温克族自治旗 the nationality
                // itself names the district. Only omit the final 族.
                short = stem.isEmpty && short.hasSuffix("族") ? String(short.dropLast()) : stem
            }
            if short.count >= 2 {
                result.insert(short)
                if suffix.hasPrefix("自治") && suffix != "自治区" { result.insert(short + suffix.suffix(1)) }
                if suffix == "新区" { result.insert(short + "新") }
                if !pinyin.isEmpty { result.insert(pinyin + latin) }
            }
        }
        return result
    }
}
