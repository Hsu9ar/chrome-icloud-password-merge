import Foundation

/// 网址的比较信息。只用于比较和显示，绝不回写到导出的网址里。
struct Site: Hashable {
    enum Kind: Hashable { case web, androidApp, other, missing }

    let kind: Kind
    /// 完全相等才视为同一网站：主机名（小写）+ 非默认端口
    let key: ExactKey
    let display: String
    /// 可注册主域名，仅用于“疑似”提示
    let baseDomain: String?
    /// 主域名的品牌部分，如 amazon.co.uk 的 amazon，仅用于“疑似”提示
    let brand: String?

    init(url: String, title: String) {
        if url.isEmpty {
            kind = .missing
            key = ExactKey("missing\0" + title)
            display = title.isEmpty ? "（无网址）" : title
            baseDomain = nil; brand = nil
            return
        }
        if url.lowercased().hasPrefix("android://") {
            let package = url.split(separator: "@", maxSplits: 1).last
                .map { $0.split(separator: "/").first.map(String.init) ?? "" } ?? ""
            kind = .androidApp
            key = ExactKey("android\0" + url)
            display = package.isEmpty ? url : "安卓应用 \(package)"
            let host = package.lowercased().split(separator: ".").reversed().joined(separator: ".")
            let base = url.contains("@") ? Site.registrable(host) : nil
            baseDomain = base; brand = Site.brand(of: base)
            return
        }
        guard let (host, port) = Site.hostAndPort(url) else {
            kind = .other
            key = ExactKey("other\0" + url)
            display = url
            baseDomain = nil; brand = nil
            return
        }
        kind = .web
        let full = port.map { "\(host):\($0)" } ?? host
        key = ExactKey("web\0" + full)
        display = full
        baseDomain = Site.registrable(host)
        brand = Site.brand(of: baseDomain)
    }

    /// 手工提取主机名，避免系统网址解析器对特殊字符做隐式改写
    static func hostAndPort(_ url: String) -> (String, Int?)? {
        var rest = Substring(url)
        var defaultPort: Int?
        if let r = url.range(of: "://"), !url[..<r.lowerBound].contains(where: { "/?#".contains($0) }) {
            switch url[..<r.lowerBound].lowercased() {
            case "https": defaultPort = 443
            case "http": defaultPort = 80
            default: return nil
            }
            rest = url[r.upperBound...]
        }
        rest = rest.prefix { !"/?#\\".contains($0) }
        if let at = rest.lastIndex(of: "@") {
            // 没有 http(s):// 又含 @，更像邮箱而不是网址
            if defaultPort == nil { return nil }
            rest = rest[rest.index(after: at)...]
        }
        var host = rest, port: Int?
        if rest.hasPrefix("[") {                              // IPv6
            guard let close = rest.firstIndex(of: "]") else { return nil }
            host = rest[...close]
            let tail = rest[rest.index(after: close)...]
            if !tail.isEmpty {
                guard tail.first == ":" else { return nil }
                if tail.count > 1 {
                    guard let p = Int(tail.dropFirst()), (1...65535).contains(p) else { return nil }
                    port = p
                }
            }
        } else if let colon = rest.firstIndex(of: ":") {
            host = rest[..<colon]
            let digits = rest[rest.index(after: colon)...]
            if !digits.isEmpty {
                guard let p = Int(digits), (1...65535).contains(p) else { return nil }
                port = p
            }
        }
        guard !host.isEmpty, !host.contains(where: { $0.isWhitespace || $0 == "," || $0 == "\"" }) else { return nil }
        // 没有协议头时，至少要像个域名
        if defaultPort == nil && !host.contains(".") && host.lowercased() != "localhost" { return nil }

        var name = host.lowercased()
        if !name.utf8.allSatisfy({ $0 < 128 }) {
            // 中文等国际化域名统一为 punycode，两种写法指向同一个网站
            if let ascii = URLComponents(string: "https://\(name)/")?.encodedHost, !ascii.contains("%") {
                name = ascii.lowercased()
            }
        }
        if port == defaultPort { port = nil }
        return (name, port)
    }

    // 只影响“疑似”提示的范围，不影响合并；名单不完整时最多是多提示或少提示。
    private static let secondLevel: Set<String> = ["com", "co", "net", "org", "gov", "edu", "ac", "ne", "or", "go", "gob", "mil", "idv", "ltd", "plc", "me", "sch", "nhs", "asn", "id"]
    private static let sharedHosts: Set<String> = [
        "github.io", "gitlab.io", "pages.dev", "workers.dev", "vercel.app", "netlify.app", "herokuapp.com",
        "web.app", "firebaseapp.com", "azurewebsites.net", "cloudfront.net", "blogspot.com", "wordpress.com",
        "myshopify.com", "appspot.com", "onrender.com", "fly.dev", "amazonaws.com", "synology.me", "duckdns.org",
    ]

    static func registrable(_ host: String) -> String? {
        if host.hasPrefix("[") { return nil }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return nil }
        if labels.count == 4, labels.allSatisfy({ Int($0) != nil }) { return nil }   // IPv4
        let lastTwo = labels.suffix(2).joined(separator: ".")
        var suffixCount = 1
        if sharedHosts.contains(lastTwo) { suffixCount = 2 }
        else if labels.last!.count == 2, secondLevel.contains(labels[labels.count - 2]) { suffixCount = 2 }
        guard labels.count > suffixCount else { return nil }
        return labels.suffix(suffixCount + 1).joined(separator: ".")
    }

    static func brand(of base: String?) -> String? { base?.split(separator: ".").first.map(String.init) }
}
