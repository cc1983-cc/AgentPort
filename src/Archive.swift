import Foundation
import CommonCrypto
import CryptoKit
import Compression

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
let fm = FileManager.default
let corrupt = Failure("[A04] 备份内的目录或文件清单不符合安全规则。请保留原包，使用新版 AgentPort 打开。")
private let incomplete = Failure("[A01] 加密数据不完整，未读到预期的内容。请核对源文件大小，或重新复制原包。")
// FileHandle.read(upToCount:) is allowed to return fewer bytes than requested.
func readExactly(_ file:FileHandle,_ count:Int,or failure:Failure) throws -> Data {
    var bytes=Data()
    while bytes.count < count {
        guard let part=try file.read(upToCount:count-bytes.count),!part.isEmpty else {throw failure}
        if bytes.isEmpty {bytes=part} else {bytes.append(part)}
    }
    return bytes
}
private let block = 1 << 20
// Older readers must not silently ignore light-mode or authorization guards.
private let magic = Data("APORT003".utf8)
func supportedArchiveHeader<T:Collection>(_ bytes:T) -> Bool where T.Element == UInt8 {
    bytes.starts(with:magic) || bytes.starts(with:"APORT002".utf8) || bytes.starts(with:"APORT001".utf8)
}
private func number<T: FixedWidthInteger>(_ n: T) -> Data {
    withUnsafeBytes(of: n.bigEndian) { Data($0) }
}
private func integer(_ data: Data) -> Int {
    data.reduce(0) { ($0 << 8) | Int($1) }
}
private func key(_ password: String, _ salt: Data) throws -> SymmetricKey {
    var out = [UInt8](repeating: 0, count: 32)
    let pass = password.precomposedStringWithCanonicalMapping
    guard !pass.isEmpty else { throw Failure("请输入备份密码。") }
    let status = pass.withCString { ptr in
        salt.withUnsafeBytes { raw in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), ptr, pass.utf8.count,
                raw.bindMemory(to: UInt8.self).baseAddress, salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &out, 32)
        }
    }
    guard status == kCCSuccess else { throw Failure("系统加密服务不可用。") }
    return SymmetricKey(data: out)
}
private func nonce(_ i: UInt64) throws -> AES.GCM.Nonce {
    try AES.GCM.Nonce(data: number(UInt32(0)) + number(i))
}
private func transform(_ data: Data, size: Int, encode: Bool) -> Data {
    var result = Data(count: size)
    let n = result.withUnsafeMutableBytes { dst in data.withUnsafeBytes { src in
        (encode ? compression_encode_buffer : compression_decode_buffer)(
            dst.bindMemory(to: UInt8.self).baseAddress!, size,
            src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_LZFSE)
    }}
    result.count = n
    return result
}

// Each frame authenticates its sizes, the stream header and its implicit sequence
// number. An authenticated empty frame is mandatory, even on a block boundary.
final class PackWriter {
    let stream: FileHandle
    private let header: Data, secret: SymmetricKey
    private var pending = Data(), index: UInt64 = 0
    private let encoder = JSONEncoder()
    init(_ file: URL, _ password: String) throws {
        var salt = Data(count: 32)
        guard salt.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }) == errSecSuccess else { throw Failure("无法生成随机盐。") }
        secret = try key(password, salt)
        header = magic + salt
        stream = try createFile(file)
        try stream.write(contentsOf: header)
    }
    private func flush() throws {
        var payload = pending.count > 64 ? transform(pending, size: pending.count, encode: true) : Data()
        if payload.isEmpty || payload.count >= pending.count { payload = pending }
        let lengths = number(UInt32(pending.count)) + number(UInt32(payload.count))
        let box = try AES.GCM.seal(payload, using: secret, nonce: nonce(index), authenticating: header + lengths)
        try stream.write(contentsOf: lengths + box.ciphertext + box.tag)
        index += 1
        pending.removeAll(keepingCapacity: true)
    }
    func append(_ bytes: Data) throws {
        var pos = 0
        while pos < bytes.count {
            let n = min(bytes.count - pos, block - pending.count)
            pending.append(bytes[pos..<(pos+n)])
            pos += n
            if pending.count == block { try flush() }
        }
    }
    func record<T: Encodable>(_ value: T) throws {
        let bytes = try encoder.encode(value)
        guard bytes.count <= block else { throw Failure("备份索引过大。") }
        try append(number(UInt32(bytes.count)))
        try append(bytes)
    }
    func finish() throws {
        if !pending.isEmpty { try flush() }
        try flush()
        try stream.synchronize()
        try stream.close()
    }
}

final class PackReader {
    let stream: FileHandle
    private let header: Data, secret: SymmetricKey
    private var pending = Data(), cursor = 0, index: UInt64 = 0
    private let length: Double
    private var completed = 0, frameSize = 0
    // Account for cached but not yet consumed bytes within a decrypted frame.
    var fraction: Double {
        let ratio = pending.isEmpty ? 0 : Double(cursor) / Double(pending.count)
        return min(1, (Double(completed) + Double(frameSize) * ratio) / length)
    }
    private let decoder = JSONDecoder()
    private static func exact(_ stream: FileHandle, _ n: Int) throws -> Data {
        try readExactly(stream,n,or:incomplete)
    }
    init(_ file: URL, _ password: String) throws {
        stream = try FileHandle(forReadingFrom: file)
        var st = stat()
        guard fstat(stream.fileDescriptor, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size > 0 else { throw incomplete }
        length = Double(st.st_size)
        header = try Self.exact(stream, magic.count + 32)
        completed = header.count
        guard supportedArchiveHeader(header) else { throw Failure("[A00] 无法识别备份格式。请使用不低于创建时版本的 AgentPort 打开原包。") }
        secret = try key(password, Data(header.suffix(32)))
    }
    private func fill() throws {
        let lengths = try Self.exact(stream, 8)
        let n = integer(lengths.prefix(4)), m = integer(lengths.suffix(4))
        guard n <= block, m <= n, m > 0 || n == 0 else { throw incomplete }
        let cipher = try Self.exact(stream, m), tag = try Self.exact(stream, 16)
        let box = try AES.GCM.SealedBox(nonce: nonce(index), ciphertext: cipher, tag: tag)
        guard let plain = try? AES.GCM.open(box, using: secret, authenticating: header + lengths) else {
            if index == 0 {throw Failure("[A02] 首块未能解锁。请核对所选备份、密码、输入法和首尾空格。首块被改动也会出现这个提示，不能据此判定整个包损坏。")}
            throw Failure("[A03] 已成功解锁，但第 \(index+1) 个数据块未通过认证。请保留原件，重新复制备份后再试。")
        }
        pending = n == m ? plain : transform(plain, size: n + 1, encode: false)
        guard pending.count == n else { throw Failure("[A05] 第 \(index+1) 个数据块通过认证，但系统未能解压。请保留原包。") }
        completed += frameSize
        frameSize = m + 24
        index += 1
        cursor = 0
    }
    func take(_ n: Int) throws -> Data {
        guard n >= 0, n <= block else { throw corrupt }
        var result = Data()
        while result.count < n {
            if cursor == pending.count { try fill() }
            guard !pending.isEmpty else { throw incomplete }
            let end = min(pending.count, cursor + n - result.count)
            result.append(pending[cursor..<end]); cursor = end
        }
        return result
    }
    func record<T: Decodable>() throws -> T {
        let bytes = try take(integer(take(4)))
        guard let value = try? decoder.decode(T.self, from: bytes) else { throw Failure("[A06] 解锁成功，但当前版本无法解析 \(T.self) 记录。请保留原包并使用更新版本。") }
        return value
    }
    func finish() throws {
        guard cursor == pending.count else { throw corrupt }
        try fill()
        guard pending.isEmpty, (try stream.read(upToCount: 1) ?? Data()).isEmpty else { throw incomplete }
        try stream.close()
    }
}

func createFile(_ file: URL) throws -> FileHandle {
    let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw Failure("无法新建 \(file.lastPathComponent)：\(String(cString: strerror(errno)))") }
    return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
}
