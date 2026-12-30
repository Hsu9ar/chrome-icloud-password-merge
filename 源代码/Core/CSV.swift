import Foundation

/// 按 UTF-8 字节解析 CSV。不使用 Swift 的 Character，因为 "\r\n" 或“引号+组合字符”
/// 会被 Swift 合并成一个字符，导致密码被误切分。
enum CSV {
    struct Row: Equatable {
        /// 该行在文件中的起始行号（从 1 开始）
        let line: Int
        let fields: [String]
        /// 非空表示该行格式有歧义，不能安全使用
        let defect: String?
    }

    enum ParseError: LocalizedError, Equatable {
        case notUTF8
        case utf16
        case unterminatedQuote(line: Int)
        case nulByte(line: Int)

        var errorDescription: String? {
            switch self {
            case .notUTF8:
                return "文件不是有效的 UTF-8 编码。为避免损坏密码，已拒绝导入。请重新从密码管理器导出，不要用 Excel 或 Numbers 另存。"
            case .utf16:
                return "文件是 UTF-16 编码，不是密码管理器导出的原始文件。请重新导出，不要用其他软件另存。"
            case .unterminatedQuote(let line):
                return "第 \(line) 行开始的引号一直没有结束，后面的内容无法可靠区分。为避免丢失记录，已拒绝导入整个文件。"
            case .nulByte(let line):
                return "第 \(line) 行含有无效的空字节，文件可能已损坏，已拒绝导入。"
            }
        }
    }

    static func parse(_ data: Data) throws -> [Row] {
        var bytes = [UInt8](data)
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) { throw ParseError.utf16 }
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        guard String(validating: bytes, as: UTF8.self) != nil else { throw ParseError.notUTF8 }

        let quote = UInt8(ascii: "\""), comma = UInt8(ascii: ","), cr: UInt8 = 13, lf: UInt8 = 10

        var rows: [Row] = []
        var fields: [String] = []
        var field: [UInt8] = []
        var defect: String?
        var line = 1, rowLine = 1, quoteLine = 1
        var quotedField = false      // 当前字段以引号开头
        var inQuotes = false
        var rowHasContent = false

        func endField() {
            // 整个文件已验证为 UTF-8，且只在 ASCII 分隔符处切分，因此这里不会产生替换字符
            fields.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
            quotedField = false
        }
        func endRow() {
            endField()
            if rowHasContent { rows.append(Row(line: rowLine, fields: fields, defect: defect)) }
            fields.removeAll()
            defect = nil
            rowHasContent = false
        }

        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == 0 { throw ParseError.nulByte(line: line) }
            let isCRLF = b == cr && i + 1 < bytes.count && bytes[i + 1] == lf

            if inQuotes {
                if b == quote {
                    if i + 1 < bytes.count, bytes[i + 1] == quote {
                        field.append(quote)
                        i += 2
                        continue
                    }
                    inQuotes = false
                } else {
                    field.append(b)
                    if b == lf || (b == cr && !isCRLF) { line += 1 }
                }
                i += 1
                continue
            }

            switch b {
            case comma:
                rowHasContent = true
                endField()
            case cr, lf:
                endRow()
                if isCRLF { i += 1 }
                line += 1
                rowLine = line
            case quote where field.isEmpty && !quotedField:
                rowHasContent = true
                quotedField = true
                inQuotes = true
                quoteLine = line
            default:
                rowHasContent = true
                if quotedField { defect = "引号结束后还有多余字符" }
                else if b == quote { defect = "未加引号的内容中出现了引号" }
                field.append(b)
            }
            i += 1
        }
        if inQuotes { throw ParseError.unterminatedQuote(line: quoteLine) }
        if rowHasContent { endRow() }
        return rows
    }

    static func encode(_ rows: [[String]]) -> Data {
        var out: [UInt8] = []
        for row in rows {
            for (index, value) in row.enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                let utf8 = Array(value.utf8)
                func isBlank(_ b: UInt8?) -> Bool { b == 32 || b == 9 }
                let needsQuotes = isBlank(utf8.first) || isBlank(utf8.last)
                    || utf8.contains { $0 == 34 || $0 == 44 || $0 == 13 || $0 == 10 }
                if needsQuotes {
                    out.append(34)
                    for b in utf8 {
                        if b == 34 { out.append(34) }
                        out.append(b)
                    }
                    out.append(34)
                } else {
                    out.append(contentsOf: utf8)
                }
            }
            out.append(contentsOf: [13, 10])
        }
        return Data(out)
    }
}
