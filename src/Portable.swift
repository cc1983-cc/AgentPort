import Foundation
import zlib

// Two narrow ZIP profiles: 1.8 contains only one compressed, encrypted APORT.
// 1.7 also included a guide and application. STORE keeps memory bounded,
// avoids recompressing ciphertext, and disallows ZIP expansion on import. We
// reconstruct the entire central directory, including offsets and Unix modes,
// from validated local records. No archive pathname is ever used for extraction.
private let invalidZip = Failure("[Z01] ZIP 结构不完整或被重新打包。请选择原始 ZIP 或其中的 .aport 文件。")
#if PORTABLE_FORCE_ZIP64
private let zipMax: UInt64 = 1 // Exercise real ZIP64 records on small sandbox fixtures.
#else
private let zipMax = UInt64(UInt32.max)
#endif
private let zipBlock = 1024 * 1024
private extension Data {
    mutating func put<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
    // Call only with fixed-width fields in a fully read record (see exact).
    func field<T: FixedWidthInteger>(_ index: Int) -> T {
        withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: index, as: T.self)) }
    }
    func updating(_ crc: UInt32) -> UInt32 {
        withUnsafeBytes { UInt32(crc32(uLong(crc), $0.bindMemory(to: UInt8.self).baseAddress, uInt(count))) }
    }
}
private extension FileHandle {
    func exact(_ length: Int) throws -> Data {
        try readExactly(self,length,or:invalidZip)
    }
}

private struct ZipItem {
    let name: String, size: UInt64, stamp: UInt32
    var offset: UInt64 = 0, crc: UInt32 = 0
    var isPack: Bool { !name.contains("/") && name.hasSuffix(".aport") }
    var isDirectory: Bool { name.hasSuffix("/") }
    var mode: UInt32 {
        if isDirectory { return 0o40755 }
        if name == "AgentPort.app/Contents/MacOS/AgentPort" { return 0o100755 }
        return isPack ? 0o100600 : 0o100644
    }
    func header(central: Bool) -> Data {
        var result = Data(), extra = Data()
        let large = size >= zipMax, shifted = central && offset >= zipMax
        let version = UInt16(large || shifted ? 45 : 20)
        if large || shifted {
            extra.put(UInt16(1)); extra.put(UInt16((large ? 16 : 0) + (shifted ? 8 : 0)))
            if large { extra.put(size); extra.put(size) }
            if shifted { extra.put(offset) }
        }
        result.put(UInt32(central ? 0x02014b50 : 0x04034b50))
        if central { result.put(UInt16(0x0300) | version) } // Unix, preserve executable bit
        result.put(version); result.put(UInt16(0x0800)); result.put(UInt16(0)) // UTF-8, STORE
        result.put(stamp); result.put(crc)
        result.put(large ? UInt32.max : UInt32(size)); result.put(large ? UInt32.max : UInt32(size))
        result.put(UInt16(name.utf8.count)); result.put(UInt16(extra.count))
        if central {
            result.put(UInt16(0)); result.put(UInt16(0)); result.put(UInt16(0))
            result.put((mode << 16) | (isDirectory ? 0x10 : 0))
            result.put(shifted ? UInt32.max : UInt32(offset))
        }
        result.append(contentsOf: name.utf8); result.append(extra)
        return result
    }
}

private struct ZipIndex {
    var entries = [ZipItem]()
    private var names = Set<String>()
    private var directories = Set<String>()
    private var packs = 0
    mutating func add(_ entry: ZipItem) throws {
        let name = entry.name, key = entry.isDirectory ? String(name.dropLast()) : name
        guard entries.count < 2048, name.utf8.count <= 1024, !name.contains("\\"), !name.contains(":"),
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              key.components(separatedBy: "/").allSatisfy(safeName), names.insert(key.lowercased()).inserted,
              entry.isPack || name == "使用说明.txt" || name.hasPrefix("AgentPort.app/"),
              entry.isPack || !key.lowercased().hasSuffix(".aport"),
              !entry.isDirectory || entry.size == 0 else { throw invalidZip }
        if let slash = key.lastIndex(of:"/"), !directories.contains(String(key[..<slash])) { throw invalidZip }
        if entry.isDirectory { directories.insert(key) }
        if entry.isPack { packs += 1; guard packs == 1 && entry.size > 0 else { throw invalidZip } }
        entries.append(entry)
    }
    func trailer(at start: UInt64) throws -> Data {
        let dataOnly = entries.count == 1 && entries[0].name.hasPrefix("AgentPort_备份_")
        let legacy = directories.contains("AgentPort.app") && names.contains("使用说明.txt")
        guard packs == 1, dataOnly || legacy else { throw invalidZip }
        var data = Data()
        for item in entries { data.append(item.header(central: true)) }
        let length = UInt32(data.count), count = UInt16(entries.count)
        if start >= zipMax {
            data.put(UInt32(0x06064b50)); data.put(UInt64(44)); data.put(UInt16(0x032d)); data.put(UInt16(45))
            data.put(UInt32(0)); data.put(UInt32(0)); data.put(UInt64(count)); data.put(UInt64(count))
            data.put(UInt64(length)); data.put(start)
            data.put(UInt32(0x07064b50)); data.put(UInt32(0)); data.put(start + UInt64(length)); data.put(UInt32(1))
        }
        data.put(UInt32(0x06054b50)); data.put(UInt32(0)); data.put(count); data.put(count)
        data.put(length); data.put(start >= zipMax ? UInt32.max : UInt32(start)); data.put(UInt16(0))
        return data
    }
}

private func zipInput(_ url: URL, size: UInt64) throws -> FileHandle {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw Failure("无法读取 \(url.lastPathComponent)。") }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var st = stat()
    guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size == size else { throw invalidZip }
    return handle
}

func zipKit(_ kit: URL, output: URL, progress: ProgressSink) throws {
    // Retain the legacy writer for compatibility fixtures only.
    try writeZip(kit, output:output, dataOnly:false, progress:progress)
}

func zipPayload(_ folder:URL, output:URL, progress:ProgressSink) throws {
    try writeZip(folder, output:output, dataOnly:true, progress:progress)
}

private func writeZip(_ kit: URL, output: URL, dataOnly: Bool, progress: ProgressSink) throws {
    let now = Calendar(identifier: .gregorian).dateComponents([.year,.month,.day,.hour,.minute,.second], from: Date())
    let day = (min(127, max(0, now.year! - 1980)) << 9) | (now.month! << 5) | now.day!
    let time = (now.hour! << 11) | (now.minute! << 5) | (now.second! / 2)
    let stamp = UInt32(day << 16 | time)
    var index = ZipIndex(), total = Stats(), stats = Stats()
    func scan(_ parent: URL, _ prefix: String) throws {
        for part in try fm.contentsOfDirectory(atPath: parent.path).sorted() {
            let url = parent.child(part)
            guard let st = try info(url), [S_IFDIR, S_IFREG].contains(st.st_mode & S_IFMT) else { throw invalidZip }
            let dir = st.st_mode & S_IFMT == S_IFDIR, name = prefix + part + (dir ? "/" : "")
            let size = dir ? 0 : st.st_size
            guard size >= 0, total.bytes <= Int64.max - size else { throw invalidZip }
            try index.add(ZipItem(name:name, size:UInt64(size), stamp:stamp))
            total.files += 1; total.bytes += size
            if dir { try scan(url, name) }
        }
    }
    guard let root = try info(kit), root.st_mode & S_IFMT == S_IFDIR else { throw invalidZip }
    try scan(kit, "")
    if dataOnly {
        guard index.entries.count == 1, index.entries[0].isPack else { throw invalidZip }
    }
    let guide = Data("在新设备打开 AgentPort，选择还原并打开原始 ZIP 或 .aport 文件。\n".utf8)
    let addGuide = !dataOnly && !index.entries.contains { $0.name == "使用说明.txt" }
    if addGuide {
        guard total.bytes <= Int64.max - Int64(guide.count) else { throw invalidZip }
        try index.add(ZipItem(name:"使用说明.txt", size:UInt64(guide.count), stamp:stamp))
        total.files += 1; total.bytes += Int64(guide.count)
    }
    let writer = try createFile(output)
    var done = false
    defer { if !done { try? writer.close(); try? fm.removeItem(at: output) } }
    func update() throws {
        try progress(TransferUpdate(.copy,"正在生成便携 ZIP",stats,total,Double(stats.bytes) / Double(max(1,total.bytes))))
    }
    try update()
    for i in index.entries.indices {
        var item = index.entries[i]
        item.offset = try writer.offset()
        try writer.write(contentsOf: item.header(central:false))
        if !item.isDirectory {
            func append(_ data: Data) throws {
                try writer.write(contentsOf:data); item.crc = data.updating(item.crc)
                stats.bytes += Int64(data.count); try update()
            }
            if addGuide && item.name == "使用说明.txt" { try append(guide) }
            else {
                let reader = try zipInput(kit.child(item.name), size:item.size)
                defer { try? reader.close() }
                var left = item.size
                while left > 0 {
                    let bytes = try reader.exact(Int(min(left, UInt64(zipBlock))))
                    try append(bytes); left -= UInt64(bytes.count)
                }
                guard (try reader.read(upToCount:1) ?? Data()).isEmpty else { throw invalidZip }
            }
            let end = try writer.offset()
            try writer.seek(toOffset:item.offset + 14)
            var crc = Data(); crc.put(item.crc); try writer.write(contentsOf:crc)
            try writer.seek(toOffset:end)
        }
        stats.files += 1; index.entries[i] = item
    }
    try writer.write(contentsOf:index.trailer(at:writer.offset()))
    try writer.synchronize(); try writer.close(); try update(); done = true
}

func verifyContainer(_ input:URL,progress:ProgressSink) throws {
    guard let st=try info(input),st.st_mode & S_IFMT == S_IFREG,st.st_size>0 else {throw invalidZip}
    try unpackZip(input,size:UInt64(st.st_size),to:nil,progress:progress)
}

private func unpackZip(_ input: URL, size: UInt64, to file: URL?, progress: ProgressSink) throws {
    let reader = try zipInput(input,size:size)
    defer { try? reader.close() }
    var index = ZipIndex()
    func update(_ position: UInt64) throws {
        let current = Stats(bytes:Int64(position)), total = Stats(bytes:Int64(size))
        try progress(TransferUpdate(.extract,"正在校验并解开迁移 ZIP",current,total,Double(position) / Double(max(1,size))))
    }
    try update(0)
    while true {
        let offset = try reader.offset()
        var header = try reader.exact(4)
        let signature: UInt32 = header.field(0)
        if signature == 0x02014b50 {
            let end = try index.trailer(at:offset)
            guard offset + UInt64(end.count) == size, try reader.exact(end.count - 4) == end.dropFirst(4),
                  (try reader.read(upToCount:1) ?? Data()).isEmpty else { throw invalidZip }
            try update(size); return
        }
        guard signature == 0x04034b50 else { throw invalidZip }
        header.append(try reader.exact(26))
        let length: UInt16 = header.field(26), ext: UInt16 = header.field(28), short: UInt32 = header.field(22)
        guard length > 0, length <= 1024, ext == (short == UInt32.max ? 20 : 0) else { throw invalidZip }
        let bytes = try reader.exact(Int(length))
        guard let name = String(data:bytes,encoding:.utf8) else { throw invalidZip }
        header.append(bytes)
        if ext > 0 { header.append(try reader.exact(Int(ext))) }
        let count: UInt64 = ext == 0 ? UInt64(short) : header.field(34 + Int(length))
        let item = ZipItem(name:name,size:count,stamp:header.field(10),offset:offset,crc:header.field(14))
        let position = try reader.offset()
        guard position <= size, count <= size - position, item.header(central:false) == header else { throw invalidZip }
        try index.add(item)
        let destination = item.isPack ? try file.map(createFile) : nil
        defer { try? destination?.close() }
        var left = count, crc: UInt32 = 0
        while left > 0 {
            let data = try reader.exact(Int(min(left,UInt64(zipBlock))))
            crc = data.updating(crc); try destination?.write(contentsOf:data)
            left -= UInt64(data.count); try update(position + count - left)
        }
        guard crc == item.crc else { throw Failure("[Z02] ZIP 的 CRC 校验不一致。尚未校验密码，请重新复制原始 ZIP。") }
        try destination?.close()
    }
}

final class OpenedPack {
    let file: URL
    private var staging: URL?
    init(_ original: URL, home: URL, progress: ProgressSink) throws {
        if original.pathExtension.lowercased() != "zip" { file = original; return }
        guard let st = try info(original), st.st_mode & S_IFMT == S_IFREG, st.st_size > 0 else { throw invalidZip }
        let dir = home.child(".AgentPort-zip-" + UUID().uuidString)
        file = dir.child("payload.aport")
        try mkdirPrivate(dir)
        do { try unpackZip(original,size:UInt64(st.st_size),to:file,progress:progress); staging = dir }
        catch { try? fm.removeItem(at:dir); throw error }
    }
    func close() {
        if let staging { try? fm.removeItem(at:staging); self.staging = nil }
    }
    deinit { close() }
}
