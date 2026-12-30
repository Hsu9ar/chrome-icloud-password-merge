import Foundation

enum Source: String, CaseIterable, Hashable {
    case chrome, apple
    var name: String { self == .chrome ? "Chrome" : "iCloud" }
}

/// 逐字节相等的字符串键。Swift 的 String 相等会忽略 Unicode 写法差异，不适用于密码。
struct ExactKey: Hashable {
    let bytes: [UInt8]
    init(_ s: String) { bytes = Array(s.utf8) }
}

/// 包装敏感内容。即使被误打印、插值或写入错误信息，也只会显示占位文字。
struct Secret: Hashable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let value: String
    init(_ value: String) { self.value = value }

    /// 唯一的明文出口，便于审计时全文搜索
    func reveal() -> String { value }

    var isEmpty: Bool { value.isEmpty }
    var key: ExactKey { ExactKey(value) }
    var description: String { "<已隐藏>" }
    var debugDescription: String { "<已隐藏>" }
    var customMirror: Mirror { Mirror(self, children: []) }

    static func == (a: Secret, b: Secret) -> Bool { a.key == b.key }
    func hash(into h: inout Hasher) { h.combine(key) }
}

struct PasswordRecord: Identifiable {
    struct ID: Hashable, Comparable {
        let source: Source
        let line: Int
        static func < (a: ID, b: ID) -> Bool {
            (a.source.rawValue, a.line) < (b.source.rawValue, b.line)
        }
    }
    let id: ID
    let title: String
    let url: String
    let username: String
    let password: Secret
    let note: Secret
    let otpAuth: Secret
    /// 该行中本应用不认识、但含有内容的列名
    let unsupportedColumns: [String]
    let site: Site

    var source: Source { id.source }
    var displayTitle: String { title.isEmpty ? site.display : title }
}

/// 无法安全解析的行。只保留行号和原因，不保留内容。
struct ProblemRow: Identifiable {
    let source: Source
    let line: Int
    let reason: String
    /// 上一条正常记录的标题，帮助用户在原文件里定位
    let after: String?
    var id: PasswordRecord.ID { .init(source: source, line: line) }
}

struct ImportedFile {
    let source: Source
    let fileName: String
    let records: [PasswordRecord]
    let problems: [ProblemRow]
    let unknownColumns: [String]
    var totalRows: Int { records.count + problems.count }
}

enum ImportError: LocalizedError, Equatable {
    case empty
    case missingColumns([String])
    case duplicateColumn(String)
    case wrongSide(expected: Source)
    case unknownFormat
    case tooLarge
    case notAFile

    var errorDescription: String? {
        switch self {
        case .empty: return "文件是空的，没有可导入的内容。"
        case .missingColumns(let c):
            return "第一行缺少必要的列：\(c.joined(separator: "、"))。请选择密码管理器导出的原始 CSV 文件。"
        case .duplicateColumn(let c): return "第一行中的列“\(c)”出现了两次，无法判断应使用哪一列，已拒绝导入。"
        case .wrongSide(let expected):
            return expected == .chrome
                ? "这看起来是 Apple 密码 App 导出的文件，请放到 iCloud 一侧。"
                : "这看起来是 Chrome 导出的文件，请放到 Chrome 一侧。"
        case .unknownFormat: return "无法识别文件格式。只支持 Chrome 和 Apple 密码 App 导出的 CSV。"
        case .tooLarge: return "文件超过 50 MB，不像是密码导出文件，已拒绝导入。"
        case .notAFile: return "请选择一个普通的 CSV 文件，不能是文件夹或快捷方式。"
        }
    }
}

enum Importer {
    static func load(_ data: Data, as source: Source, fileName: String) throws -> ImportedFile {
        let rows = try CSV.parse(data)
        guard let header = rows.first else { throw ImportError.empty }
        if header.defect != nil { throw ImportError.unknownFormat }

        let names = header.fields.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        var index: [String: Int] = [:]
        for (i, n) in names.enumerated() where !n.isEmpty {
            if index[n] != nil { throw ImportError.duplicateColumn(header.fields[i]) }
            index[n] = i
        }
        let missing = ["url", "username", "password"].filter { index[$0] == nil }
        if !missing.isEmpty { throw ImportError.missingColumns(missing) }

        let looksApple = index["title"] != nil && index["name"] == nil
        let looksChrome = index["name"] != nil && index["title"] == nil
        guard looksApple || looksChrome else { throw ImportError.unknownFormat }
        if looksApple && source == .chrome { throw ImportError.wrongSide(expected: .chrome) }
        if looksChrome && source == .apple { throw ImportError.wrongSide(expected: .apple) }

        let titleCol = source == .chrome ? "name" : "title"
        let noteCol = source == .chrome ? "note" : "notes"
        let known: Set<String> = source == .chrome
            ? ["name", "url", "username", "password", "note"]
            : ["title", "url", "username", "password", "notes", "otpauth"]
        let unknown = names.enumerated().filter { !known.contains($0.element) }

        var records: [PasswordRecord] = []
        var problems: [ProblemRow] = []
        for row in rows.dropFirst() {
            if let defect = row.defect {
                problems.append(.init(source: source, line: row.line, reason: defect, after: records.last?.displayTitle))
                continue
            }
            if row.fields.count != names.count {
                problems.append(.init(source: source, line: row.line,
                    reason: "应有 \(names.count) 列，实际有 \(row.fields.count) 列",
                    after: records.last?.displayTitle))
                continue
            }
            func value(_ column: String) -> String { index[column].map { row.fields[$0] } ?? "" }
            let title = value(titleCol), url = value("url")
            records.append(PasswordRecord(
                id: .init(source: source, line: row.line),
                title: title, url: url, username: value("username"),
                password: Secret(value("password")), note: Secret(value(noteCol)),
                otpAuth: Secret(source == .apple ? value("otpauth") : ""),
                unsupportedColumns: unknown.filter { !row.fields[$0.offset].isEmpty }
                    .map { header.fields[$0.offset].isEmpty ? "（无名列）" : header.fields[$0.offset] },
                site: Site(url: url, title: title)))
        }
        return ImportedFile(source: source, fileName: fileName, records: records, problems: problems,
                            unknownColumns: unknown.map { header.fields[$0.offset].isEmpty ? "（无名列）" : header.fields[$0.offset] })
    }
}
