import Foundation

/// 应用中唯一读写磁盘的地方。只处理用户通过选择窗口或拖拽提供的位置。
enum SafeFile {
    enum WriteError: LocalizedError {
        case wouldOverwriteSource
        case notAFile
        case failed(String)
        case verifyFailed

        var errorDescription: String? {
            switch self {
            case .wouldOverwriteSource: return "您选择的位置是刚才导入的原始文件。为保护原始文件，不允许覆盖，请换一个文件名。"
            case .notAFile: return "这个位置不是普通文件，请换一个文件名。"
            case .failed(let reason): return "写入失败：\(reason)"
            case .verifyFailed: return "写入后回读的内容不一致，请删除这个文件，换一个位置重试。"
            }
        }
    }

    static func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { throw ImportError.notAFile }
        guard (values.fileSize ?? 0) <= 50_000_000 else { throw ImportError.tooLarge }
        return try Data(contentsOf: url)
    }

    /// 设备号 + 文件号，能识别改名、硬链接和符号链接
    static func identity(_ url: URL) -> String? {
        var info = stat()
        return stat(url.path, &info) == 0 ? "\(info.st_dev):\(info.st_ino)" : nil
    }

    /// 直接写入目标文件，不产生临时副本；仅当前用户可读写；写完后回读核对
    static func write(_ data: Data, to url: URL, protecting sources: Set<String>) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        // 先不截断地打开，确认不是原始文件后再清空，避免检查与写入之间出现空隙
        let fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw WriteError.failed(String(cString: strerror(errno))) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw WriteError.notAFile }
        if sources.contains("\(info.st_dev):\(info.st_ino)") { throw WriteError.wouldOverwriteSource }
        guard ftruncate(fd, 0) == 0, fchmod(fd, 0o600) == 0 else { throw WriteError.failed(String(cString: strerror(errno))) }

        var offset = 0
        try data.withUnsafeBytes { buffer in
            while offset < buffer.count {
                let n = Darwin.write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    let reason = String(cString: strerror(errno))
                    ftruncate(fd, 0)
                    throw WriteError.failed(reason)
                }
                offset += n
            }
        }
        guard fsync(fd) == 0 else { throw WriteError.failed(String(cString: strerror(errno))) }

        var back = Data(count: data.count + 1)
        var total = 0
        back.withUnsafeMutableBytes { buffer in
            while total < buffer.count {
                let n = pread(fd, buffer.baseAddress! + total, buffer.count - total, off_t(total))
                if n <= 0 { break }
                total += n
            }
        }
        guard total == data.count, back.prefix(total) == data else { throw WriteError.verifyFailed }

        // 尽量不让时间机器备份这份明文；失败不影响导出
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }

    /// 判断是否位于常见云同步目录。只能识别常见情况，不能保证识别全部
    static func cloudWarning(_ url: URL) -> String? {
        let folder = url.deletingLastPathComponent()
        let path = folder.resolvingSymlinksInPath().path + "/"
        let lower = path.lowercased()
        let known: [(String, String)] = [
            ("/library/mobile documents/", "iCloud Drive"), ("/library/cloudstorage/", "云同步目录"),
            ("dropbox", "Dropbox"), ("onedrive", "OneDrive"), ("google drive", "Google Drive"), ("googledrive", "Google Drive"),
            ("nutstore", "坚果云"), ("坚果云", "坚果云"), ("baidunetdisk", "百度网盘"), ("百度网盘", "百度网盘"),
            ("synologydrive", "Synology Drive"), ("/box/", "Box"), ("pcloud", "pCloud"), ("夸克网盘", "夸克网盘"),
        ]
        if let hit = known.first(where: { lower.contains($0.0) }) {
            return "这个位置看起来在 \(hit.1) 里，未加密的密码文件可能会被上传到网上。"
        }
        if FileManager.default.isUbiquitousItem(at: folder) {
            return "这个文件夹正在通过 iCloud 同步，未加密的密码文件可能会被上传到网上。"
        }
        let parts = folder.pathComponents
        if parts.count >= 4, parts[1] == "Users", ["Desktop", "Documents"].contains(parts[3]) {
            return "“桌面”和“文稿”文件夹可能开启了 iCloud 同步，本应用无法确定。建议改存到“下载”文件夹，或自己新建的本地文件夹。"
        }
        return nil
    }
}
