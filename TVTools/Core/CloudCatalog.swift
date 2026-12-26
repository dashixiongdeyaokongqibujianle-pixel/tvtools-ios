import Foundation

/// 云端应用清单条目。字段缺失时给默认值，避免单个条目写错导致整份清单解析失败。
struct CloudItem: Codable, Identifiable {
    let id: String
    let name: String
    let ver: String
    let pkg: String
    let tag: String
    let size: Int64
    let apk: String
    let desc: String
    let icon: String
    let panUrl: String
    let panPwd: String

    enum CodingKeys: String, CodingKey {
        case id, name, ver, pkg, tag, size, apk, desc, icon, panUrl, panPwd
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id     = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name   = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        ver    = try c.decodeIfPresent(String.self, forKey: .ver) ?? ""
        pkg    = try c.decodeIfPresent(String.self, forKey: .pkg) ?? ""
        tag    = try c.decodeIfPresent(String.self, forKey: .tag) ?? ""
        size   = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        apk    = try c.decodeIfPresent(String.self, forKey: .apk) ?? ""
        desc   = try c.decodeIfPresent(String.self, forKey: .desc) ?? ""
        icon   = try c.decodeIfPresent(String.self, forKey: .icon) ?? ""
        panUrl = try c.decodeIfPresent(String.self, forKey: .panUrl) ?? ""
        panPwd = try c.decodeIfPresent(String.self, forKey: .panPwd) ?? ""
    }
}

struct CloudIndex: Codable {
    let updated: String?
    let apps: [CloudItem]

    enum CodingKeys: String, CodingKey { case updated, apps }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updated = try c.decodeIfPresent(String.self, forKey: .updated) ?? ""
        apps = try c.decodeIfPresent([CloudItem].self, forKey: .apps) ?? []
    }
}

enum CloudError: LocalizedError {
    case badStatus(Int)
    case itemNotFound(String)
    case badSize

    var errorDescription: String? {
        switch self {
        case .badStatus(let code): return "云端返回错误（HTTP \(code)），检查一下手机网络"
        case .itemNotFound(let id): return "云端清单里没有「\(id)」这个包"
        case .badSize: return "下载的文件不完整，请重试"
        }
    }
}

enum CloudCatalog {
    static let base = "https://tvdesktop-tools.app.workbuddy.host"
    static let share = "AYDOJGBW5N"

    static func indexURL(_ lib: String) -> URL {
        URL(string: "\(base)/\(lib)/apps.json?sharecode=\(share)")!
    }

    static func apkURL(_ lib: String, apk: String) -> URL {
        URL(string: "\(base)/\(lib)/\(apk)?sharecode=\(share)")!
    }

    /// 云端官方图标（相对路径默认按 desktop/ 解析，如 icons/aerial.png）
    static func iconURL(_ icon: String, lib: String = "desktop") -> URL? {
        guard !icon.isEmpty else { return nil }
        let s = icon.hasPrefix("http") ? icon : "\(base)/\(lib)/\(icon)"
        return URL(string: s + (s.contains("?") ? "&" : "?") + "sharecode=\(share)")
    }

    /// 外部网盘直达链接（不追加站点口令）
    static func externalURL(_ s: String) -> URL? {
        guard !s.isEmpty else { return nil }
        return URL(string: s)
    }

    static func fetch(_ lib: String) async throws -> [CloudItem] {
        let (data, resp) = try await URLSession.shared.data(from: indexURL(lib))
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw CloudError.badStatus((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        let idx = try JSONDecoder().decode(CloudIndex.self, from: data)
        return idx.apps
    }

    /// 下载 APK 到 App 沙盒，返回本地路径。带进度回调；已下载且大小一致则直接复用。
    static func download(_ lib: String, item: CloudItem,
                         progress: @escaping (Int) -> Void) async throws -> URL {
        let dir = LocalFiles.directory("downloads")
        let dest = dir.appendingPathComponent(item.apk)

        // 缓存复用：文件在、且大小对得上
        if FileManager.default.fileExists(atPath: dest.path), item.size > 0,
           let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path),
           let n = attrs[.size] as? NSNumber, n.int64Value == item.size {
            progress(100)
            return dest
        }

        let (bytes, resp) = try await URLSession.shared.bytes(from: apkURL(lib, apk: item.apk))
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw CloudError.badStatus((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        let total = http.expectedContentLength   // -1 表示服务器没给长度
        var buffer = Data()
        var wrote: Int64 = 0
        // URLSession.AsyncBytes 逐字节返回（Element == UInt8），不是分块
        for try await byte in bytes {
            buffer.append(byte)
            wrote += 1
            if total > 0, wrote % 4096 == 0 {
                progress(Int(min(Int64(100), wrote * 100 / total)))
            }
        }
        if item.size > 0 && wrote != item.size {
            throw CloudError.badSize
        }
        try buffer.write(to: dest)
        progress(100)
        return dest
    }
}
