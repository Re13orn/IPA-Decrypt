import CommonCrypto
import CryptoKit
import Foundation
import ZIPFoundation

@main struct FairPlayArchitectureTests {
    private static let cpuARM: UInt32 = 0x0000000c
    private static let cpuARM64: UInt32 = 0x0100000c
    private static let pageSize = 4096

    static func main() throws {
        let fixtures = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let credential = try Data(contentsOf: fixtures.appendingPathComponent("credential.bin"))
        let plaintext = try Data(contentsOf: fixtures.appendingPathComponent("expected.bin"))
        let sourceArchive = try Archive(url: fixtures.appendingPathComponent("encrypted.ipa"), accessMode: .read)
        let sinf = try read("Payload/Test.app/SC_Info/Test.sinf", from: sourceArchive)
        let work = try unwrap(sinf, key: credential)

        let armRecord = Data((1...32).map(UInt8.init))
        let arm64Record = Data((33...64).map(UInt8.init))
        let armv7 = makeSlice(cpu: cpuARM, subtype: 9, record: armRecord, work: work,
                              pageIndex: 2, plaintext: plaintext)
        let arm64 = makeSlice(cpu: cpuARM64, subtype: 0, record: arm64Record, work: work,
                              pageIndex: 5, plaintext: plaintext)
        let nestedARMv7 = makeSlice(cpu: cpuARM, subtype: 9, record: armRecord, work: work,
                                    pageIndex: 1, plaintext: plaintext)
        let storeMetadata = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>apple-id</key><string>buyer@example.com</string>
        <key>userName</key><string>Buyer Name</string>
        <key>playlistName</key><string>Buyer Name</string>
        <key>itemName</key><string>Synthetic App</string>
        <key>com.apple.iTunesStore.downloadInfo</key><dict>
        <key>accountInfo</key><dict><key>AppleID</key><string>buyer@example.com</string></dict>
        <key>purchaseDate</key><string>2026-12-13T10:00:00Z</string>
        </dict>
        </dict></plist>
        """.utf8)
        let appInfo = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>CFBundleShortVersionString</key><string>3.14.1</string>
        <key>CFBundleVersion</key><string>2718</string>
        <key>CFBundleIcons</key><dict>
        <key>CFBundlePrimaryIcon</key><dict>
        <key>CFBundleIconFiles</key><array><string>AppIcon60x60</string></array>
        </dict></dict>
        </dict></plist>
        """.utf8)
        let appIcon = Data("synthetic-icon".utf8)
        let executable = makeFatMachO(armv7: armv7, arm64: arm64)
        let supf = makeSUPF(entries: [(cpuARM, 9, armRecord), (cpuARM64, 0, arm64Record)])
        let nestedSUPF = makeSUPF(entries: [(cpuARM, 9, armRecord)])

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("universal.ipa")
        let output = directory.appendingPathComponent("decrypted.ipa")
        try makeArchive(at: input, members: [
            "Payload/Test.app/Test": executable,
            "Payload/Test.app/SC_Info/Test.sinf": sinf,
            "Payload/Test.app/SC_Info/Test.supf": supf,
            "Payload/Test.app/Info.plist": appInfo,
            "Payload/Test.app/AppIcon60x60@2x.png": appIcon,
            "Payload/Test.app/AppIcon76x76@2x~ipad.png": Data("larger-ipad-icon".utf8),
            "Payload/Test.app/PlugIns/Legacy.appex/Legacy": nestedARMv7,
            "Payload/Test.app/PlugIns/Legacy.appex/SC_Info/Legacy.sinf": sinf,
            "Payload/Test.app/PlugIns/Legacy.appex/SC_Info/Legacy.supf": nestedSUPF,
            "iTunesMetadata.plist": storeMetadata,
            "Payload/Test.app/resource.txt": Data("unchanged".utf8),
        ])

        try Data("stale decrypted output".utf8).write(to: output)
        try FairPlay.decrypt(source: input, destination: output, keys: [credential])
        let bundleMetadata = FairPlay.bundleMetadata(source: output)
        precondition(bundleMetadata?.appVersion == "3.14.1" && bundleMetadata?.buildVersion == "2718")
        precondition(FairPlay.appIconData(source: output) == appIcon)
        let result = try Archive(url: output, accessMode: .read)
        let decrypted = try read("Payload/Test.app/Test", from: result)
        precondition(decrypted[armv7CryptID..<(armv7CryptID + 4)].allSatisfy { $0 == 0 })
        precondition(decrypted[arm64CryptID..<(arm64CryptID + 4)].allSatisfy { $0 == 0 })
        precondition(decrypted[armv7CryptOffset..<(armv7CryptOffset + pageSize)] == plaintext)
        precondition(decrypted[arm64CryptOffset..<(arm64CryptOffset + pageSize)] == plaintext)
        let decryptedNested = try read("Payload/Test.app/PlugIns/Legacy.appex/Legacy", from: result)
        precondition(decryptedNested[thinARMv7CryptID..<(thinARMv7CryptID + 4)].allSatisfy { $0 == 0 })
        precondition(decryptedNested[pageSize..<(2 * pageSize)] == plaintext)
        precondition(result.contains { entry in
            entry.path.split(separator: "/").contains {
                String($0).caseInsensitiveCompare("SC_Info") == .orderedSame
            }
        })
        let originalMetadata = try read("iTunesMetadata.plist", from: result)
        precondition(originalMetadata.contains(Data("buyer@example.com".utf8)))

        let redacted = directory.appendingPathComponent("redacted.ipa")
        try FairPlay.removingAccountData(source: output, destination: redacted)
        let redactedArchive = try Archive(url: redacted, accessMode: .read)
        precondition(!redactedArchive.contains { entry in
            entry.path.split(separator: "/").contains {
                String($0).caseInsensitiveCompare("SC_Info") == .orderedSame
            }
        })
        let scrubbedMetadata = try read("iTunesMetadata.plist", from: redactedArchive)
        let metadata = try PropertyListSerialization.propertyList(
            from: scrubbedMetadata, options: [], format: nil
        ) as? [String: Any]
        precondition(metadata?["apple-id"] == nil)
        precondition(metadata?["userName"] == nil)
        precondition(metadata?["playlistName"] == nil)
        precondition(metadata?["itemName"] as? String == "Synthetic App")
        let download = metadata?["com.apple.iTunesStore.downloadInfo"] as? [String: Any]
        precondition(download?["accountInfo"] == nil)
        precondition(download?["purchaseDate"] != nil)
        let resource = try read("Payload/Test.app/resource.txt", from: redactedArchive)
        precondition(resource == Data("unchanged".utf8))
        print("PASS FairPlay: ARMv7 decryption and optional account-data redaction")
    }

    private static let armv7Base = 0x1000
    private static let arm64Base = 0x4000
    private static let armv7CryptID = armv7Base + 28 + 16
    private static let arm64CryptID = arm64Base + 32 + 16
    private static let thinARMv7CryptID = 28 + 16
    private static let armv7CryptOffset = armv7Base + pageSize
    private static let arm64CryptOffset = arm64Base + pageSize

    private static func read(_ path: String, from archive: Archive) throws -> Data {
        guard let entry = archive[path] else { fatalError("Missing archive member: \(path)") }
        var data = Data()
        let checksum = try archive.extract(entry) { data.append($0) }
        precondition(checksum == entry.checksum)
        return data
    }

    private static func makeArchive(at url: URL, members: [String: Data]) throws {
        let archive = try Archive(url: url, accessMode: .create)
        for path in members.keys.sorted() {
            let bytes = members[path]!
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count),
                                 compressionMethod: .deflate) { position, size in
                bytes.subdata(in: Int(position)..<(Int(position) + size))
            }
        }
    }

    private static func makeSlice(cpu: UInt32, subtype: UInt32, record: Data, work: Data,
                                  pageIndex: Int, plaintext: Data) -> Data {
        precondition(plaintext.count == pageSize)
        precondition(record.count == 32)
        let is64 = cpu == cpuARM64
        let headerSize = is64 ? 32 : 28
        let commandSize = is64 ? 24 : 20
        var slice = Data(count: 2 * pageSize)
        put32(&slice, at: 0, value: is64 ? 0xfeedfacf : 0xfeedface)
        put32(&slice, at: 4, value: cpu)
        put32(&slice, at: 8, value: subtype)
        put32(&slice, at: 12, value: 2)
        put32(&slice, at: 16, value: 1)
        put32(&slice, at: 20, value: UInt32(commandSize))
        put32(&slice, at: headerSize, value: is64 ? 0x2c : 0x21)
        put32(&slice, at: headerSize + 4, value: UInt32(commandSize))
        put32(&slice, at: headerSize + 8, value: UInt32(pageSize))
        put32(&slice, at: headerSize + 12, value: UInt32(pageSize))
        put32(&slice, at: headerSize + 16, value: 1)
        let key = try! derive(record.prefix(16), index: pageIndex, work: work)
        let encrypted = try! aes(plaintext, key: key, iv: record.subdata(in: 16..<32), encrypt: true)
        let roundTrip = try! aes(encrypted, key: key, iv: record.subdata(in: 16..<32))
        precondition(roundTrip == plaintext)
        slice.replaceSubrange(pageSize..<(2 * pageSize), with: encrypted)
        return slice
    }

    private static func makeFatMachO(armv7: Data, arm64: Data) -> Data {
        precondition(armv7.count == 2 * pageSize && arm64.count == 2 * pageSize)
        var result = Data(count: 0x6000)
        put32(&result, at: 0, value: 0xcafebabe, bigEndian: true)
        put32(&result, at: 4, value: 2, bigEndian: true)
        putFatEntry(&result, at: 8, cpu: cpuARM, subtype: 9, offset: armv7Base, size: armv7.count, align: 12)
        putFatEntry(&result, at: 28, cpu: cpuARM64, subtype: 0, offset: arm64Base, size: arm64.count, align: 14)
        result.replaceSubrange(armv7Base..<(armv7Base + armv7.count), with: armv7)
        result.replaceSubrange(arm64Base..<(arm64Base + arm64.count), with: arm64)
        return result
    }

    private static func putFatEntry(_ data: inout Data, at offset: Int, cpu: UInt32, subtype: UInt32,
                                    offset binaryOffset: Int, size: Int, align: UInt32) {
        put32(&data, at: offset, value: cpu, bigEndian: true)
        put32(&data, at: offset + 4, value: subtype, bigEndian: true)
        put32(&data, at: offset + 8, value: UInt32(binaryOffset), bigEndian: true)
        put32(&data, at: offset + 12, value: UInt32(size), bigEndian: true)
        put32(&data, at: offset + 16, value: align, bigEndian: true)
    }

    private static func makeSUPF(entries: [(cpu: UInt32, subtype: UInt32, record: Data)]) -> Data {
        let entrySize = 48
        var result = Data(count: 12 + entries.count * entrySize)
        result[0] = 5
        result.replaceSubrange(1..<4, with: Data("510".utf8))
        put32(&result, at: 4, value: UInt32(result.count - 8), bigEndian: true)
        put32(&result, at: 8, value: UInt32(entries.count), bigEndian: true)
        for (index, entry) in entries.enumerated() {
            putSUPFEntry(&result, at: 12 + index * entrySize, cpu: entry.cpu,
                         subtype: entry.subtype, record: entry.record)
        }
        return result
    }

    private static func putSUPFEntry(_ data: inout Data, at offset: Int, cpu: UInt32,
                                     subtype: UInt32, record: Data) {
        put32(&data, at: offset, value: 44, bigEndian: true)
        put32(&data, at: offset + 4, value: cpu, bigEndian: true)
        put32(&data, at: offset + 8, value: subtype, bigEndian: true)
        put32(&data, at: offset + 12, value: 1, bigEndian: true)
        data.replaceSubrange((offset + 16)..<(offset + 48), with: record)
    }

    private static func put32(_ data: inout Data, at offset: Int, value: UInt32,
                              bigEndian: Bool = false) {
        var encoded = bigEndian ? value.bigEndian : value.littleEndian
        withUnsafeBytes(of: &encoded) {
            data.replaceSubrange(offset..<(offset + 4), with: $0)
        }
    }

    private static func unwrap(_ sinf: Data, key: Data) throws -> Data {
        let root = try field(sinf, "sinf", in: 0..<sinf.count)
        let schi = try field(sinf, "schi", in: root)
        let name = sinf.subdata(in: try field(sinf, "name", in: schi)).prefix { $0 != 0 }
        let iv = sinf.subdata(in: try field(sinf, "iviv", in: schi))
        var wrapped = sinf.subdata(in: try field(sinf, "priv", in: schi))
        if wrapped.count == 440, wrapped.suffix(8).allSatisfy({ $0 == 0 }) { wrapped.removeLast(8) }
        precondition([432, 448].contains(wrapped.count) && iv.count == 16 && key.count == 16)
        let work = try aes(wrapped, key: Data(key.map { $0 ^ 48 }),
                           iv: Data(Insecure.MD5.hash(data: Data(name) + iv)))
        precondition(work.prefix(4) == Data("itun".utf8))
        return work.subdata(in: 24..<40)
    }

    private static func field(_ data: Data, _ name: String, in range: Range<Int>) throws -> Range<Int> {
        var cursor = range.lowerBound
        while cursor < range.upperBound {
            let size = Int(u32(data, cursor, bigEndian: true))
            precondition(size >= 8 && cursor + size <= range.upperBound)
            if data.subdata(in: (cursor + 4)..<(cursor + 8)) == Data(name.utf8) {
                return (cursor + 8)..<(cursor + size)
            }
            cursor += size
        }
        fatalError("Missing license field \(name)")
    }

    private static func u32(_ data: Data, _ offset: Int, bigEndian: Bool = false) -> UInt32 {
        UInt32(decode(data.subdata(in: offset..<(offset + 4)), bigEndian: bigEndian))
    }

    private static func aes(_ data: Data, key: Data, iv: Data?, encrypt: Bool = false) throws -> Data {
        var output = Data(count: data.count + kCCBlockSizeAES128)
        var written = 0
        let length = output.count
        let iv = iv ?? Data()
        let status = output.withUnsafeMutableBytes { destination in
            key.withUnsafeBytes { keyBytes in
                iv.withUnsafeBytes { ivBytes in
                    data.withUnsafeBytes { bytes in
                        CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(iv.isEmpty ? kCCOptionECBMode : 0), keyBytes.baseAddress, key.count,
                                ivBytes.baseAddress, bytes.baseAddress, data.count, destination.baseAddress,
                                length, &written)
                    }
                }
            }
        }
        precondition(status == kCCSuccess && written == data.count)
        return output.prefix(written)
    }

    private static func derive(_ wrapped: Data, index: Int, work: Data) throws -> Data {
        var shifted = (UInt64(index) << 12).bigEndian
        let page = withUnsafeBytes(of: &shifted) { Data($0) }
        let inputs = [Data(wrapped.suffix(8)) + page, wrapped, page + wrapped.prefix(8)]
        let words = try inputs.map { bytes -> [UInt64] in
            let transformed = try aes(bytes, key: work, iv: nil, encrypt: true)
            return (0..<8).map {
                decode(transformed.subdata(in: ($0 * 2)..<($0 * 2 + 2)), bigEndian: true)
            }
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

    private static func decode(_ data: Data, bigEndian: Bool) -> UInt64 {
        data.enumerated().reduce(0) { result, item in
            let shift = bigEndian ? (data.count - item.offset - 1) * 8 : item.offset * 8
            return result | (UInt64(item.element) << shift)
        }
    }
}
