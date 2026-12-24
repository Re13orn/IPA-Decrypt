// SPDX-License-Identifier: GPL-3.0-only
// Swift implementation based on EthanArbuckle/fairplay-decrypt's core.py and decrypt.py.
import CommonCrypto
import CryptoKit
import Foundation
import ZIPFoundation

struct LabError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum FairPlay {
    struct BundleMetadata {
        let appVersion: String
        let buildVersion: String?
    }

    // Structural recovery check only; decryption still verifies payload data and licenses.
    static func isCompleteIPA(_ file: URL) -> Bool {
        guard let archive = try? Archive(url: file, accessMode: .read, pathEncoding: nil) else { return false }
        return archive.contains { $0.path.hasPrefix("Payload/") && $0.path.contains(".app/") }
    }

    static func bundleMetadata(source: URL) -> BundleMetadata? {
        guard let archive = try? Archive(url: source, accessMode: .read, pathEncoding: nil) else { return nil }
        for entry in archive {
            let parts = entry.path.split(separator: "/")
            guard parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app"),
                  parts[2] == "Info.plist", entry.type == .file,
                  let data = try? read(entry, archive: archive, max: 8 * 1024 * 1024),
                  let plist = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil
                  ) as? [String: Any] else { continue }
            let appVersion = bundleVersionString(plist["CFBundleShortVersionString"])
            guard let appVersion, !appVersion.isEmpty else { continue }
            let build = bundleVersionString(plist["CFBundleVersion"]).flatMap { $0.isEmpty ? nil : $0 }
            return BundleMetadata(appVersion: appVersion, buildVersion: build)
        }
        return nil
    }

    static func appIconData(source: URL) -> Data? {
        guard let archive = try? Archive(url: source, accessMode: .read, pathEncoding: nil) else { return nil }
        var bundlePath: String?
        var info: [String: Any] = [:]
        var candidates: [(entry: Entry, name: String, bundle: String)] = []
        for entry in archive {
            let parts = entry.path.split(separator: "/")
            guard parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app"), entry.type == .file else { continue }
            let bundle = "Payload/" + String(parts[1])
            if parts[2] == "Info.plist", bundlePath == nil,
               let bytes = try? read(entry, archive: archive, max: 8 * 1024 * 1024),
               let plist = try? PropertyListSerialization.propertyList(
                from: bytes, options: [], format: nil
               ) as? [String: Any] {
                bundlePath = bundle
                info = plist
            } else if entry.path.lowercased().hasSuffix(".png") {
                candidates.append((entry, String(parts[2]).lowercased(), bundle))
            }
        }
        guard let bundlePath else { return nil }
        let baseNames = iconFileNames(in: info).map { $0.lowercased() }
        var scored: [(entry: Entry, name: String, score: Int)] = []
        for candidate in candidates where candidate.bundle == bundlePath {
            let name = candidate.name
            var score = 0
            if baseNames.contains(where: { base in
                name == base + ".png" || name.hasPrefix(base + "@") || name.hasPrefix(base + "~") || name.hasPrefix(base + "-")
            }) {
                score = 1_000
            } else if ["appicon", "app-icon", "app_icon", "expo"].contains(where: { name.contains($0) }) {
                score = 300
            }
            guard score > 0 else { continue }
            if name.contains("60x60") { score += 200 }
            else if name.contains("76x76") { score += 100 }
            if name.contains("@3x") { score += 60 }
            else if name.contains("@2x") { score += 40 }
            scored.append((candidate.entry, name, score))
        }
        guard let best = scored.max(by: { $0.score < $1.score }) else { return nil }
        return try? read(best.entry, archive: archive, max: 8 * 1024 * 1024)
    }

    private static func iconFileNames(in info: [String: Any]) -> [String] {
        var names: [String] = []
        func append(_ value: String) {
            var name = value
            if name.lowercased().hasSuffix(".png") { name.removeLast(4) }
            guard !name.isEmpty, !names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
            names.append(name)
        }
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            guard let icons = info[key] as? [String: Any] else { continue }
            for value in icons.values {
                guard let primary = value as? [String: Any],
                      let files = primary["CFBundleIconFiles"] as? [String] else { continue }
                files.forEach(append)
            }
        }
        (info["CFBundleIconFiles"] as? [String])?.forEach(append)
        if let file = info["CFBundleIconFile"] as? String { append(file) }
        return names
    }

    private static func bundleVersionString(_ value: Any?) -> String? {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }

    private static let cpuARM: UInt32 = 0x0000000c
    private static let cpuARM64: UInt32 = 0x0100000c
    private static let cpuARM64_32: UInt32 = 0x0200000c
    private static let pageSize = 4096
    private static let storeMetadataMember = "iTunesMetadata.plist"
    private static let maxStoreMetadataBytes = 16 * 1024 * 1024
    private static let accountMetadataKeys: Set<String> = [
        "apple-id", "appleid", "username", "playlistname", "firstname", "lastname",
        "purchaserid", "downloaderid", "dspersonid", "altdsid", "familyid", "accountinfo",
    ]

    private struct Slice {
        let base, offset, size, cryptID: Int
        let cpu: UInt32
        let subtype: UInt32
    }

    static func decrypt(source: URL, destination: URL, keys: [Data]) throws {
        guard !keys.isEmpty else { throw LabError("请在账户页面导入 FairPlay 凭据。") }
        let input = try Archive(url: source, accessMode: .read)
        var entries = [String: Entry]()
        for entry in input {
            guard entries.updateValue(entry, forKey: entry.path) == nil else {
                throw LabError("IPA 里有重复的文件路径。")
            }
        }
        let manifest = entries.keys.filter { $0.hasSuffix(".supf") && $0.contains("/SC_Info/") }
        var plans = [String: (Entry, Entry)]()
        for path in manifest.sorted() {
            guard let boundary = path.range(of: "/SC_Info/", options: .backwards) else { continue }
            let bundle = String(path[..<boundary.lowerBound])
            let version5 = path.hasSuffix(".v5.supf")
            let file = String(path[boundary.upperBound...].dropLast(version5 ? 8 : 5))
            let binary = bundle + "/" + file
            guard let supf = entries[path], let executable = entries[binary], executable.type == .file else {
                throw LabError("SUPF 对应的可执行文件缺失。")
            }
            if !version5, entries[bundle + "/SC_Info/" + file + ".v5.supf"] != nil { continue }
            let local = entries[bundle + "/SC_Info/" + file + (version5 ? ".v4.sinf" : ".sinf")]
                ?? entries[bundle + "/SC_Info/" + file + ".sinf"]
            let parent = local == nil ? try parentLicense(for: bundle, entries: entries, archive: input) : nil
            guard let sinf = local ?? parent else { continue }
            plans[binary] = (sinf, supf)
        }
        guard !plans.isEmpty else { throw LabError("IPA 缺少受支持的 SINF 和 SUPF 记录。") }

        let temporary = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let result = temporary.appendingPathComponent("result.ipa")
        let output = try Archive(url: result, accessMode: .create)
        let staged = temporary.appendingPathComponent("member")
        var changed = 0
        for entry in input {
            try Task.checkCancellation()
            guard !entry.path.hasPrefix("/"),
                  !entry.path.contains("\\"),
                  !entry.path.split(separator: "/").contains("..") else {
                throw LabError("IPA 包含不安全的文件路径。")
            }
            if entry.type == .directory {
                try output.addEntry(with: entry.path, type: .directory, uncompressedSize: Int64(0)) { _, _ in Data() }
                continue
            }
            if entry.type == .symlink {
                let target = try read(entry, archive: input, max: 64 * 1024)
                try output.addEntry(with: entry.path, type: .symlink, uncompressedSize: Int64(target.count)) { position, size in
                    target.subdata(in: Int(position)..<(Int(position) + size))
                }
                continue
            }
            guard try input.extract(entry, to: staged) == entry.checksum else {
                throw LabError("IPA 文件 CRC 校验失败。")
            }
            defer { try? FileManager.default.removeItem(at: staged) }
            let plan = plans[entry.path]
            if plan != nil {
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
            }
            let handle = try plan != nil ? FileHandle(forUpdating: staged) : FileHandle(forReadingFrom: staged)
            defer { try? handle.close() }
            guard let size = Int(exactly: entry.uncompressedSize) else {
                throw LabError("IPA 文件尺寸无效。")
            }
            let file = MachOFile(handle: handle, count: size)
            if let plan {
                let slices = try slices(in: file)
                if !slices.isEmpty {
                    let sinf = try read(plan.0, archive: input, max: 1024 * 1024)
                    let supf = try read(plan.1, archive: input, max: 32 * 1024 * 1024)
                    let work = keys.lazy.compactMap { try? unwrap(sinf, key: $0) }.first
                    guard let work else { throw LabError("FairPlay 凭据与此 IPA 的许可证不匹配。") }
                    try decrypt(file, slices: slices, supf: supf, work: work)
                    changed += 1
                }
            }
            try output.addEntry(with: entry.path, type: .file, uncompressedSize: Int64(size),
                                modificationDate: entry.fileAttributes[.modificationDate] as? Date ?? .now,
                                permissions: entry.fileAttributes[.posixPermissions] as? UInt16,
                                compressionMethod: .deflate) { position, size in
                try Task.checkCancellation()
                return try file.read(at: Int(position), length: size)
            }
        }
        guard changed > 0 else { throw LabError("没有找到需要解密的 ARM Mach-O。") }
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: result)
        } else {
            try FileManager.default.moveItem(at: result, to: destination)
        }
    }

    static func removingAccountData(source: URL, destination: URL) throws {
        let fileManager = FileManager.default
        guard source.standardizedFileURL != destination.standardizedFileURL else {
            throw LabError("脱敏输出不能覆盖当前解密包。")
        }
        let scoped = destination.startAccessingSecurityScopedResource()
        defer { if scoped { destination.stopAccessingSecurityScopedResource() } }
        let input = try Archive(url: source, accessMode: .read)
        var entries = [String: Entry]()
        for entry in input {
            guard entries.updateValue(entry, forKey: entry.path) == nil else {
                throw LabError("IPA 里有重复的文件路径。")
            }
        }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try fileManager.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: temporary) }
        let result = temporary.appendingPathComponent("redacted.ipa")
        let output = try Archive(url: result, accessMode: .create)
        let staged = temporary.appendingPathComponent("member")
        for entry in input {
            try Task.checkCancellation()
            guard !entry.path.hasPrefix("/"),
                  !entry.path.contains("\\"),
                  !entry.path.split(separator: "/").contains("..") else {
                throw LabError("IPA 包含不安全的文件路径。")
            }
            if isLicenseMember(entry.path) { continue }
            if entry.path.caseInsensitiveCompare(storeMetadataMember) == .orderedSame {
                guard entry.type == .file else { continue }
                if let metadata = try scrubStoreMetadata(entry, archive: input) {
                    try output.addEntry(
                        with: entry.path, type: .file, uncompressedSize: Int64(metadata.count),
                        modificationDate: entry.fileAttributes[.modificationDate] as? Date ?? .now,
                        permissions: entry.fileAttributes[.posixPermissions] as? UInt16,
                        compressionMethod: .deflate
                    ) { position, size in
                        metadata.subdata(in: Int(position)..<(Int(position) + size))
                    }
                }
                continue
            }
            if entry.type == .directory {
                try output.addEntry(with: entry.path, type: .directory, uncompressedSize: Int64(0)) { _, _ in Data() }
                continue
            }
            if entry.type == .symlink {
                let target = try read(entry, archive: input, max: 64 * 1024)
                try output.addEntry(with: entry.path, type: .symlink, uncompressedSize: Int64(target.count)) { position, size in
                    target.subdata(in: Int(position)..<(Int(position) + size))
                }
                continue
            }
            guard try input.extract(entry, to: staged) == entry.checksum else {
                throw LabError("IPA 文件 CRC 校验失败。")
            }
            defer { try? fileManager.removeItem(at: staged) }
            let handle = try FileHandle(forReadingFrom: staged)
            defer { try? handle.close() }
            guard let size = Int(exactly: entry.uncompressedSize) else {
                throw LabError("IPA 文件尺寸无效。")
            }
            let file = MachOFile(handle: handle, count: size)
            try output.addEntry(
                with: entry.path, type: .file, uncompressedSize: Int64(size),
                modificationDate: entry.fileAttributes[.modificationDate] as? Date ?? .now,
                permissions: entry.fileAttributes[.posixPermissions] as? UInt16,
                compressionMethod: .deflate
            ) { position, size in
                try Task.checkCancellation()
                return try file.read(at: Int(position), length: size)
            }
        }
        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: result)
        } else {
            try fileManager.moveItem(at: result, to: destination)
        }
    }

    private static func isLicenseMember(_ path: String) -> Bool {
        path.split(separator: "/").contains {
            String($0).caseInsensitiveCompare("SC_Info") == .orderedSame
        }
    }

    private static func scrubStoreMetadata(_ entry: Entry, archive: Archive) throws -> Data? {
        guard entry.uncompressedSize <= UInt64(maxStoreMetadataBytes) else { return nil }
        let data = try read(entry, archive: archive, max: maxStoreMetadataBytes)
        guard var metadata = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        ) as? [String: Any] else { return nil }
        for key in Array(metadata.keys) where accountMetadataKeys.contains(key.lowercased()) {
            metadata.removeValue(forKey: key)
        }
        for key in Array(metadata.keys) {
            guard key.caseInsensitiveCompare("com.apple.iTunesStore.downloadInfo") == .orderedSame,
                  var download = metadata[key] as? [String: Any] else { continue }
            for field in Array(download.keys) where field.caseInsensitiveCompare("accountInfo") == .orderedSame {
                download.removeValue(forKey: field)
            }
            metadata[key] = download
        }
        let format: PropertyListSerialization.PropertyListFormat =
            data.starts(with: Data("bplist00".utf8)) ? .binary : .xml
        return try? PropertyListSerialization.data(fromPropertyList: metadata, format: format, options: 0)
    }

    private static func read(_ entry: Entry, archive: Archive, max: Int) throws -> Data {
        guard entry.uncompressedSize <= UInt64(max) else { throw LabError("IPA 中的许可证或可执行文件过大。") }
        var data = Data()
        data.reserveCapacity(Int(entry.uncompressedSize))
        let crc = try archive.extract(entry) { data.append($0) }
        guard crc == entry.checksum else { throw LabError("IPA 文件 CRC 校验失败。") }
        return data
    }

    private static func parentLicense(for bundle: String, entries: [String: Entry], archive: Archive) throws -> Entry? {
        var parent = bundle
        while let separator = parent.lastIndex(of: "/") {
            parent = String(parent[..<separator])
            guard parent.hasSuffix(".app"), let info = entries[parent + "/Info.plist"] else { continue }
            let bytes = try read(info, archive: archive, max: 4 * 1024 * 1024)
            let plist = try PropertyListSerialization.propertyList(from: bytes, options: [], format: nil) as? [String: Any]
            if let name = plist?["CFBundleExecutable"] as? String {
                if let license = entries[parent + "/SC_Info/" + name + ".v4.sinf"] ?? entries[parent + "/SC_Info/" + name + ".sinf"] {
                    return license
                }
            }
        }
        return nil
    }

    private struct MachOFile {
        let handle: FileHandle
        let count: Int

        func read(at offset: Int, length: Int) throws -> Data {
            guard offset >= 0, length >= 0, offset <= count, length <= count - offset else {
                throw LabError("二进制记录超出文件边界。")
            }
            if length == 0 { return Data() }
            try handle.seek(toOffset: UInt64(offset))
            guard let bytes = try handle.read(upToCount: length), bytes.count == length else {
                throw LabError("读取 IPA 文件内容时数据不完整。")
            }
            return bytes
        }

        func write(_ bytes: Data, at offset: Int) throws {
            guard offset >= 0, offset <= count, bytes.count <= count - offset else {
                throw LabError("二进制记录超出文件边界。")
            }
            try handle.seek(toOffset: UInt64(offset))
            try handle.write(contentsOf: bytes)
        }

        func uint(_ offset: Int, bytes: Int, big: Bool) throws -> UInt64 {
            try read(at: offset, length: bytes).uint(0, bytes: bytes, big: big)
        }

        func u32(_ offset: Int, big: Bool = false) throws -> UInt32 {
            UInt32(try uint(offset, bytes: 4, big: big))
        }
    }

    private static func slices(in data: MachOFile) throws -> [Slice] {
        let magic = try data.u32(0, big: true)
        var machos = [(base: Int, length: Int, cpu: UInt32, subtype: UInt32)]()
        if [0xcafebabe, 0xcafebabf, 0xbebafeca, 0xbfbafeca].contains(magic) {
            let swapped = magic == 0xbebafeca || magic == 0xbfbafeca
            let wide = magic == 0xcafebabf || magic == 0xbfbafeca
            let count = Int(try data.u32(4, big: !swapped))
            guard (1...32).contains(count) else { throw LabError("无效的 Fat Mach-O。") }
            let entrySize = wide ? 32 : 20
            guard count <= (data.count - 8) / entrySize else { throw LabError("无效的 Fat Mach-O。") }
            let tableEnd = 8 + count * entrySize
            for i in 0..<count {
                let start = 8 + i * entrySize
                let cpu = try data.u32(start, big: !swapped)
                guard isSupportedARM(cpu) else { continue }
                let subtype = try data.u32(start + 4, big: !swapped)
                let offset = wide ? try data.uint(start + 8, bytes: 8, big: !swapped)
                    : UInt64(try data.u32(start + 8, big: !swapped))
                let size = wide ? try data.uint(start + 16, bytes: 8, big: !swapped)
                    : UInt64(try data.u32(start + 12, big: !swapped))
                guard size > 0, offset >= UInt64(tableEnd), offset <= UInt64(data.count),
                      size <= UInt64(data.count) - offset else { throw LabError("Mach-O 切片越界。") }
                machos.append((Int(offset), Int(size), cpu, subtype))
            }
        } else if magic == 0xcffaedfe || magic == 0xcefaedfe {
            let cpu = try data.u32(4)
            guard isSupportedARM(cpu) else { throw LabError("不支持该 Mach-O 格式。") }
            machos.append((0, data.count, cpu, try data.u32(8)))
        } else {
            throw LabError("不支持该 Mach-O 格式。")
        }
        guard !machos.isEmpty else { throw LabError("不支持该 Mach-O 格式。") }
        return try machos.compactMap { base, length, expectedCPU, expectedSubtype in
            let thinMagic = try data.u32(base)
            let is64 = thinMagic == 0xfeedfacf
            guard is64 || thinMagic == 0xfeedface else { throw LabError("无效的 Mach-O 切片。") }
            let headerSize = is64 ? 32 : 28
            guard length >= headerSize else { throw LabError("无效的 Mach-O 切片。") }
            let cpu = try data.u32(base + 4)
            let subtype = try data.u32(base + 8)
            guard cpu == expectedCPU, subtype == expectedSubtype, isSupportedARM(cpu),
                  is64 ? cpu == cpuARM64 : (cpu == cpuARM || cpu == cpuARM64_32) else {
                throw LabError("不支持该 Mach-O 格式。")
            }
            let commands = Int(try data.u32(base + 16))
            let commandBytes = Int(try data.u32(base + 20))
            guard commandBytes <= length - headerSize else { throw LabError("无效的 Mach-O 切片。") }
            let end = base + headerSize + commandBytes
            guard commands <= 1000, commands <= commandBytes / 8 else { throw LabError("无效的 Mach-O 切片。") }
            var cursor = base + headerSize
            var found: Slice?
            var seen = false
            for _ in 0..<commands {
                guard end - cursor >= 8 else { throw LabError("Mach-O 加载指令无效。") }
                let command = try data.u32(cursor)
                let size = Int(try data.u32(cursor + 4))
                guard size >= 8, cursor + size <= end else { throw LabError("Mach-O 加载指令无效。") }
                if command == 0x21 || command == 0x2c {
                    let minimum = command == 0x2c ? 24 : 20
                    guard command == (is64 ? 0x2c : 0x21), !seen, size >= minimum else {
                        throw LabError("Mach-O 加密指令无效。")
                    }
                    seen = true
                    let offset = Int(try data.u32(cursor + 8))
                    let bytes = Int(try data.u32(cursor + 12))
                    let crypt = try data.u32(cursor + 16)
                    if crypt != 0 {
                        guard crypt == 1, bytes > 0, bytes % pageSize == 0,
                              offset + bytes <= length, end <= base + offset else {
                            throw LabError("不支持此 Mach-O 加密区间。")
                        }
                        found = Slice(base: base, offset: offset, size: bytes, cryptID: cursor + 16,
                                      cpu: cpu, subtype: subtype)
                    }
                }
                cursor += size
            }
            guard cursor == end else { throw LabError("Mach-O 加载指令长度不一致。") }
            return found
        }
    }

    private static func isSupportedARM(_ cpu: UInt32) -> Bool {
        cpu == cpuARM || cpu == cpuARM64 || cpu == cpuARM64_32
    }

    private static func field(_ data: Data, _ name: String, in range: Range<Int>) throws -> Range<Int> {
        var cursor = range.lowerBound
        var match: Range<Int>?
        while cursor < range.upperBound {
            let size = Int(try data.u32(cursor, big: true))
            guard size >= 8, cursor + size <= range.upperBound else { throw LabError("许可证记录损坏。") }
            if data.subdata(in: (cursor + 4)..<(cursor + 8)) == Data(name.utf8) {
                guard match == nil else { throw LabError("许可证记录重复。") }
                match = (cursor + 8)..<(cursor + size)
            }
            cursor += size
        }
        guard let match else { throw LabError("许可证缺少必要记录。") }
        return match
    }

    static func credentialMatches(_ credential: Data, license: Data) -> Bool { (try? unwrap(license, key: credential)) != nil }

    static func matchingLicenses(source: URL, keys: [Data], sourceName: String, sourceJobID: UUID?, downloadOwner: String?) -> [CredentialVerificationMatch] {
        guard let archive = try? Archive(url: source, accessMode: .read, pathEncoding: nil) else { return [] }
        var result: [CredentialVerificationMatch] = []
        let unique = Array(Set(keys))
        for entry in archive where entry.path.contains("/SC_Info/") && entry.path.hasSuffix(".sinf") {
            guard let sinf = try? read(entry, archive: archive, max: 1024 * 1024),
                  let key = unique.first(where: { credentialMatches($0, license: sinf) }),
                  let root = try? field(sinf, "sinf", in: 0..<sinf.count),
                  let schi = try? field(sinf, "schi", in: root),
                  let userRange = try? field(sinf, "user", in: schi), userRange.count == 4,
                  let keyRange = try? field(sinf, "key ", in: schi), keyRange.count == 4,
                  let separator = entry.path.range(of: "/SC_Info/") else { continue }
            let bundle = String(entry.path[..<separator.lowerBound])
            var info: [String: Any] = [:]
            if let infoEntry = archive[bundle + "/Info.plist"], let plist = try? read(infoEntry, archive: archive, max: 8 * 1024 * 1024),
               let decoded = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any] { info = decoded }
            let user = sinf.subdata(in: userRange).map { String(format: "%02x", $0) }.joined()
            let licenseKey = sinf.subdata(in: keyRange).map { String(format: "%02x", $0) }.joined()
            let appName = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? URL(fileURLWithPath: bundle).deletingPathExtension().lastPathComponent
            let proof = CredentialLicenseEvidence(appName: appName, bundleID: info["CFBundleIdentifier"] as? String ?? "", user: user, key: licenseKey,
                triggerUser: user, triggerKey: licenseKey, verificationKind: "ipa-license", sourceName: sourceName, sourceJobID: sourceJobID, verifiedAt: Date(), downloadOwner: downloadOwner)
            result.append(CredentialVerificationMatch(data: key, evidence: proof))
        }
        return result
    }

    private static func unwrap(_ sinf: Data, key: Data) throws -> Data {
        let root = try field(sinf, "sinf", in: 0..<sinf.count)
        guard root == 8..<sinf.count else { throw LabError("无效的 SINF。") }
        let schi = try field(sinf, "schi", in: root)
        let name = sinf.subdata(in: try field(sinf, "name", in: schi)).prefix { $0 != 0 }
        let iv = sinf.subdata(in: try field(sinf, "iviv", in: schi))
        var wrapped = sinf.subdata(in: try field(sinf, "priv", in: schi))
        if wrapped.count == 440, wrapped.suffix(8).allSatisfy({ $0 == 0 }) { wrapped.removeLast(8) }
        guard [432, 448].contains(wrapped.count), iv.count == 16,
              key.count == 16 else { throw LabError("不支持此 SINF 许可证格式。") }
        let work = try aes(wrapped, key: Data(key.map { $0 ^ 48 }),
                           iv: Data(Insecure.MD5.hash(data: Data(name) + iv)))
        guard work.prefix(4) == Data("itun".utf8), work[20..<24] == Data("key ".utf8),
              work[44..<48] == Data("iviv".utf8) else { throw LabError("凭据不匹配。") }
        return work.subdata(in: 24..<40)
    }

    private static func record(_ supf: Data, pages required: Int, cpu: UInt32, subtype: UInt32) throws -> Int {
        guard supf.count >= 12, [3, 5].contains(supf[0]),
              ["507", "510", "612"].contains(String(decoding: supf[1..<4], as: UTF8.self)) else {
            throw LabError("不支持此 SUPF 格式。")
        }
        let header = supf[0] == 3 ? 32 : 12
        let count = Int(try supf.u32(8, big: true))
        guard (1...16).contains(count) else { throw LabError("SUPF 架构数量无效。") }
        var cursor = 12
        for _ in 0..<count {
            let length = Int(try supf.u32(cursor, big: true))
            guard length >= header, cursor + 4 + length <= supf.count else { throw LabError("SUPF 记录损坏。") }
            if try supf.u32(cursor + 4, big: true) == cpu, try supf.u32(cursor + 8, big: true) == subtype {
                let pages = Int(try supf.u32(cursor + header, big: true))
                guard pages >= required, length >= header + pages * 32 else { throw LabError("SUPF 页密钥缺失。") }
                return cursor + 4 + header
            }
            cursor += length + 4
        }
        throw LabError("SUPF 缺少对应的架构记录。")
    }

    private static func decrypt(_ file: MachOFile, slices: [Slice], supf: Data, work: Data) throws {
        let pagesPerBatch = 64
        for slice in slices {
            let count = slice.size / pageSize
            let start = try record(supf, pages: count, cpu: slice.cpu, subtype: slice.subtype)
            for first in stride(from: 0, to: count, by: pagesPerBatch) {
                try Task.checkCancellation()
                try autoreleasepool {
                    let batchCount = min(pagesPerBatch, count - first)
                    let fileOffset = slice.base + slice.offset + first * pageSize
                    var batch = try file.read(at: fileOffset, length: batchCount * pageSize)
                    for i in 0..<batchCount {
                        let position = start + (first + i) * 32
                        let page = (i * pageSize)..<((i + 1) * pageSize)
                        let offset = fileOffset + page.lowerBound
                        let key = try derive(supf.subdata(in: position..<(position + 16)), index: offset / pageSize, work: work)
                        let clear = try aes(batch.subdata(in: page), key: key, iv: supf.subdata(in: (position + 16)..<(position + 32)))
                        batch.replaceSubrange(page, with: clear)
                    }
                    try file.write(batch, at: fileOffset)
                }
            }
            try file.write(Data(repeating: 0, count: 4), at: slice.cryptID)
        }
    }

    private static func aes(_ data: Data, key: Data, iv: Data?, encrypt: Bool = false) throws -> Data {
        var output = Data(count: data.count + kCCBlockSizeAES128)
        var written = 0
        let length = output.count
        let iv = iv ?? Data()
        let status = output.withUnsafeMutableBytes { dest in
            key.withUnsafeBytes { keyBytes in
                iv.withUnsafeBytes { ivBytes in
                    data.withUnsafeBytes { bytes in
                        CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(iv.isEmpty ? kCCOptionECBMode : 0), keyBytes.baseAddress, key.count,
                                ivBytes.baseAddress, bytes.baseAddress, data.count, dest.baseAddress, length, &written)
                    }
                }
            }
        }
        guard status == kCCSuccess, written == data.count else { throw LabError("AES 处理失败。") }
        return output.prefix(written)
    }

    private static func derive(_ wrapped: Data, index: Int, work: Data) throws -> Data {
        var shifted = (UInt64(index) << 12).bigEndian
        let page = withUnsafeBytes(of: &shifted) { Data($0) }
        let inputs = [Data(wrapped.suffix(8)) + page, wrapped, page + wrapped.prefix(8)]
        let words = try inputs.map { bytes -> [UInt64] in
            let transformed = try aes(bytes, key: work, iv: nil, encrypt: true)
            return try (0..<8).map { try transformed.uint($0 * 2, bytes: 2, big: true) }
        }
        let first = zip(finish(words[0]), words[1]).map(^)
        let second = zip(finish(first), words[2]).map(^)
        return Data(finish(second).flatMap { [UInt8($0 >> 8), UInt8(truncatingIfNeeded: $0)] })
    }

    private static func finish(_ state: [UInt64]) -> [UInt64] {
        let selectors = [[(0,1),(2,3),(4,5),(6,7)], [(2,1),(0,3),(4,7),(6,5)],
                         [(2,0),(4,1),(6,3),(7,5)], [(1,2),(4,0),(7,3),(5,6)]]
        let constants: [UInt64] = [0x68547c2e, 0x7e05e1de, 0xd495038b, 0x0ab24add]
        var src = state
        for round in selectors {
            src = zip(round, constants).flatMap { pair, constant in
                let mixed = src[pair.0] + src[pair.1]
                let x = ((mixed * mixed) & 0xffffffff) ^ (mixed >> 16) ^ constant
                return [x & 0xffff, x >> 16]
            }
        }
        let finalSelectors = [[0,1,2,3], [0,2,4,6], [0,3,5,7], [4,5,6,7]]
        let finalConstants: [UInt64] = [0x5b7198c7, 0xeb5de22c, 0x0f8aa8fa, 0xf6e1bb3f]
        let dst = zip(finalSelectors, finalConstants).flatMap { q, constant in
            let a = (src[q[1]] << 16) | src[q[0]]
            let b = (src[q[3]] << 16) | src[q[2]]
            let mixed = (a + b) & 0xffffffff
            let square = mixed * mixed
            let x = (square & 0xffffffff) ^ (square >> 32) ^ constant
            return [x & 0xffff, x >> 16]
        }
        return zip(state, dst).map(^)
    }
}

private extension Data {
    func uint(_ offset: Int, bytes: Int, big: Bool) throws -> UInt64 {
        guard offset >= 0, offset <= count, bytes <= count - offset else { throw LabError("二进制记录超出文件边界。") }
        var number: UInt64 = 0
        for step in 0..<bytes {
            let index = startIndex + offset + (big ? step : bytes - 1 - step)
            number = (number << 8) | UInt64(self[index])
        }
        return number
    }
    func u32(_ offset: Int, big: Bool = false) throws -> UInt32 {
        UInt32(try uint(offset, bytes: 4, big: big))
    }
}
