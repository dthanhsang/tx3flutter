import Foundation
import Network
import Security

/// Client TCP ADB thuần Swift nói trực tiếp giao thức dây chính thức của Google (CNXN/AUTH/OPEN/OKAY/WRTE/CLSE).
/// Hỗ trợ đa luồng (multiplex) trên **1 kết nối TCP duy nhất** để Android 7.1 (Amlogic TX3mini...) không bị treo/timeout:
/// - Chạy lệnh `shell:<command>` nguyên văn
/// - Đẩy file qua `sync:` (dùng đẩy `scrcpy-server.jar`)
/// - Mở socket `localabstract:scrcpy` nhận luồng H.264 gốc từ scrcpy
final class DirectADBClient {
    private static let cmdCNXN: UInt32 = 0x4E584E43 // "CNXN"
    private static let cmdAUTH: UInt32 = 0x48545541 // "AUTH"
    private static let cmdOPEN: UInt32 = 0x4E45504F // "OPEN"
    private static let cmdOKAY: UInt32 = 0x59414B4F // "OKAY"
    private static let cmdCLSE: UInt32 = 0x45534C43 // "CLSE"
    private static let cmdWRTE: UInt32 = 0x45545257 // "WRTE"

    private static let adbVersion: UInt32 = 0x01000001
    private static let maxData: UInt32 = 256 * 1024
    private static let authToken: UInt32 = 1
    private static let authSignature: UInt32 = 2
    private static let authRSAPublicKey: UInt32 = 3

    private static let sha1DigestInfoPrefix: [UInt8] = [
        0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2B, 0x0E,
        0x03, 0x02, 0x1A, 0x05, 0x00, 0x04, 0x14
    ]

    private struct Packet {
        let command: UInt32
        let arg0: UInt32
        let arg1: UInt32
        let payload: Data
    }

    private final class StreamState {
        let localId: UInt32
        var remoteId: UInt32 = 0
        var openContinuation: CheckedContinuation<UInt32, Error>?
        var writeAckContinuation: CheckedContinuation<Void, Error>?
        var onData: ((Data) -> Void)?
        var onClose: (() -> Void)?
        var closed = false

        init(localId: UInt32) {
            self.localId = localId
        }
    }

    private let host: String
    private let port: UInt16
    private let privateKey: SecKey
    private let publicKey: SecKey
    private let queue = DispatchQueue(label: "adbbox.direct.adb", qos: .userInteractive)
    private var readBuffer = Data()
    private var connection: NWConnection?
    private let stateLock = NSLock()
    private var nextLocalId: UInt32 = 1
    private var streams: [UInt32: StreamState] = [:]
    private var readerTask: Task<Void, Never>?
    private var _isConnected = false

    var isConnected: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isConnected
    }

    init(host: String, port: UInt16, privateKey: SecKey, publicKey: SecKey) {
        self.host = host
        self.port = port
        self.privateKey = privateKey
        self.publicKey = publicKey
    }

    // MARK: - Connection

    func connect(timeout: TimeInterval = 45) async throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw Self.makeError("Cổng ADB không hợp lệ: \(port)")
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        connection = conn
        try await waitReady(conn, timeout: min(timeout, 12))

        try await sendPacket(
            command: Self.cmdCNXN,
            arg0: Self.adbVersion,
            arg1: Self.maxData,
            payload: Data("host::\0".utf8)
        )

        var sentSignature = false
        var sentPublicKey = false
        let deadline = Date().addingTimeInterval(timeout)

        while Date() < deadline {
            let remaining = max(1, deadline.timeIntervalSinceNow)
            let pkt = try await readPacket(timeout: remaining)

            switch pkt.command {
            case Self.cmdCNXN:
                stateLock.lock()
                _isConnected = true
                stateLock.unlock()
                startReaderLoop()
                return

            case Self.cmdAUTH where pkt.arg0 == Self.authToken:
                if !sentSignature {
                    sentSignature = true
                    let signature = try signToken(pkt.payload)
                    try await sendPacket(
                        command: Self.cmdAUTH,
                        arg0: Self.authSignature,
                        arg1: 0,
                        payload: signature
                    )
                } else if !sentPublicKey {
                    sentPublicKey = true
                    let pubKeyPayload = try encodeAndroidRSAPublicKey(comment: "ADBBox-iPhone")
                    try await sendPacket(
                        command: Self.cmdAUTH,
                        arg0: Self.authRSAPublicKey,
                        arg1: 0,
                        payload: pubKeyPayload
                    )
                } else {
                    throw Self.makeError("cannot authenticate \(host):\(port)")
                }

            default:
                continue
            }
        }

        close()
        throw Self.makeError("timeout waiting for CNXN from \(host):\(port)")
    }

    private func startReaderLoop() {
        readerTask?.cancel()
        readerTask = Task { [weak self] in
            while let self, self.isConnected {
                do {
                    let pkt = try await self.readPacket(timeout: 600)
                    await self.handleIncomingPacket(pkt)
                } catch {
                    self.closeAllStreams(error: error)
                    break
                }
            }
        }
    }

    private func handleIncomingPacket(_ pkt: Packet) async {
        let localId = pkt.arg1
        stateLock.lock()
        let stream = streams[localId]
        stateLock.unlock()

        guard let stream else { return }

        switch pkt.command {
        case Self.cmdOKAY:
            stream.remoteId = pkt.arg0
            if let cont = stream.openContinuation {
                stream.openContinuation = nil
                cont.resume(returning: pkt.arg0)
            } else if let cont = stream.writeAckContinuation {
                stream.writeAckContinuation = nil
                cont.resume()
            }

        case Self.cmdWRTE:
            if stream.remoteId == 0 {
                stream.remoteId = pkt.arg0
            }
            if !pkt.payload.isEmpty {
                stream.onData?(pkt.payload)
            }
            try? await sendPacket(
                command: Self.cmdOKAY,
                arg0: stream.localId,
                arg1: stream.remoteId,
                payload: Data()
            )

        case Self.cmdCLSE:
            let remote = stream.remoteId != 0 ? stream.remoteId : pkt.arg0
            stateLock.lock()
            streams.removeValue(forKey: localId)
            stream.closed = true
            stateLock.unlock()

            try? await sendPacket(
                command: Self.cmdCLSE,
                arg0: localId,
                arg1: remote,
                payload: Data()
            )

            if let cont = stream.openContinuation {
                stream.openContinuation = nil
                cont.resume(throwing: Self.makeError("stream refused"))
            }
            if let cont = stream.writeAckContinuation {
                stream.writeAckContinuation = nil
                cont.resume(throwing: Self.makeError("stream closed"))
            }
            stream.onClose?()

        default:
            break
        }
    }

    private func closeAllStreams(error: Error) {
        stateLock.lock()
        _isConnected = false
        let all = Array(streams.values)
        streams.removeAll()
        stateLock.unlock()

        for s in all {
            s.closed = true
            if let cont = s.openContinuation {
                s.openContinuation = nil
                cont.resume(throwing: error)
            }
            if let cont = s.writeAckContinuation {
                s.writeAckContinuation = nil
                cont.resume(throwing: error)
            }
            s.onClose?()
        }
    }

    private func allocateStream() -> StreamState {
        stateLock.lock()
        defer { stateLock.unlock() }
        let id = nextLocalId
        nextLocalId &+= 1
        if nextLocalId == 0 { nextLocalId = 1 }
        let s = StreamState(localId: id)
        streams[id] = s
        return s
    }

    private func openStream(_ destination: String, timeout: TimeInterval = 10) async throws -> StreamState {
        guard isConnected else {
            throw Self.makeError("not connected")
        }
        let stream = allocateStream()
        let remoteId: UInt32 = try await withCheckedThrowingContinuation { cont in
            stream.openContinuation = cont
            Task {
                do {
                    try await self.sendPacket(
                        command: Self.cmdOPEN,
                        arg0: stream.localId,
                        arg1: 0,
                        payload: Data((destination + "\0").utf8)
                    )
                } catch {
                    self.stateLock.lock()
                    self.streams.removeValue(forKey: stream.localId)
                    let pending = stream.openContinuation
                    stream.openContinuation = nil
                    self.stateLock.unlock()
                    pending?.resume(throwing: error)
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                self.stateLock.lock()
                let pending = stream.openContinuation
                stream.openContinuation = nil
                if pending != nil {
                    self.streams.removeValue(forKey: stream.localId)
                }
                self.stateLock.unlock()
                pending?.resume(throwing: Self.makeError("timeout opening \(destination)"))
            }
        }
        stream.remoteId = remoteId
        return stream
    }

    private func writeStream(_ stream: StreamState, data: Data, timeout: TimeInterval = 15) async throws {
        guard isConnected, !stream.closed else {
            throw Self.makeError("stream closed")
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            stream.writeAckContinuation = cont
            Task {
                do {
                    try await self.sendPacket(
                        command: Self.cmdWRTE,
                        arg0: stream.localId,
                        arg1: stream.remoteId,
                        payload: data
                    )
                } catch {
                    let pending = stream.writeAckContinuation
                    stream.writeAckContinuation = nil
                    pending?.resume(throwing: error)
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                let pending = stream.writeAckContinuation
                stream.writeAckContinuation = nil
                pending?.resume(throwing: Self.makeError("timeout writing stream"))
            }
        }
    }

    private func closeStream(_ stream: StreamState) async {
        stateLock.lock()
        let wasPresent = streams.removeValue(forKey: stream.localId) != nil
        stream.closed = true
        stateLock.unlock()
        if wasPresent, stream.remoteId != 0, isConnected {
            try? await sendPacket(
                command: Self.cmdCLSE,
                arg0: stream.localId,
                arg1: stream.remoteId,
                payload: Data()
            )
        }
    }

    // MARK: - High-level Shell / Sync / Stream API (tất cả chạy chung 1 kết nối TCP)

    func executeShell(_ command: String, timeout: TimeInterval = 20) async throws -> String {
        let stream = try await openStream("shell:\(command)", timeout: min(timeout, 10))
        let lock = NSLock()
        var output = Data()

        return try await withCheckedThrowingContinuation { cont in
            var resumed = false
            func finish(_ text: String) {
                lock.lock()
                guard !resumed else { lock.unlock(); return }
                resumed = true
                lock.unlock()
                cont.resume(returning: text)
            }

            stream.onData = { chunk in
                lock.lock()
                output.append(chunk)
                lock.unlock()
            }
            stream.onClose = {
                lock.lock()
                let snap = output
                lock.unlock()
                let text = String(data: snap, encoding: .utf8) ?? String(decoding: snap, as: UTF8.self)
                finish(text)
            }

            queue.asyncAfter(deadline: .now() + timeout) {
                lock.lock()
                let snap = output
                lock.unlock()
                Task { await self.closeStream(stream) }
                let text = String(data: snap, encoding: .utf8) ?? String(decoding: snap, as: UTF8.self)
                finish(text)
            }
        }
    }

    /// Đẩy file nhị phân lên Android Box qua giao thức chuẩn ADB `sync:` (dùng đẩy `scrcpy-server.jar`)
    func pushFile(data: Data, remotePath: String, mode: UInt32 = 0o100644) async throws {
        let stream = try await openStream("sync:", timeout: 10)
        defer { Task { await self.closeStream(stream) } }

        let lock = NSLock()
        var reply = Data()
        stream.onData = { chunk in
            lock.lock()
            reply.append(chunk)
            lock.unlock()
        }

        // Gửi header SEND
        let pathSpec = "\(remotePath),\(mode)"
        let pathBytes = Data(pathSpec.utf8)
        var sendPkt = Data()
        sendPkt.append(contentsOf: [0x53, 0x45, 0x4E, 0x44]) // "SEND"
        sendPkt.appendLittleEndian(UInt32(pathBytes.count))
        sendPkt.append(pathBytes)
        try await writeStream(stream, data: sendPkt, timeout: 15)

        // Gửi từng khối DATA <= 32 KB
        let chunkSize = 32 * 1024
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunkSize, data.count)
            let chunk = data.subdata(in: offset..<end)
            var dataPkt = Data(capacity: 8 + chunk.count)
            dataPkt.append(contentsOf: [0x44, 0x41, 0x54, 0x41]) // "DATA"
            dataPkt.appendLittleEndian(UInt32(chunk.count))
            dataPkt.append(chunk)
            try await writeStream(stream, data: dataPkt, timeout: 15)
            offset = end
        }

        // Gửi DONE + timestamp
        var donePkt = Data(capacity: 8)
        donePkt.append(contentsOf: [0x44, 0x4F, 0x4E, 0x45]) // "DONE"
        donePkt.appendLittleEndian(UInt32(Date().timeIntervalSince1970))
        try await writeStream(stream, data: donePkt, timeout: 15)

        // Chờ phản hồi OKAY / FAIL
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            lock.lock()
            let current = reply
            lock.unlock()
            if current.count >= 8 {
                let tag = String(data: current.prefix(4), encoding: .ascii) ?? ""
                if tag == "OKAY" {
                    return
                } else if tag == "FAIL" {
                    let msgLen = Int(current.readUInt32LE(at: 4))
                    let msg = String(data: current.dropFirst(8).prefix(msgLen), encoding: .utf8) ?? "sync failed"
                    throw Self.makeError("adb push lỗi: \(msg)")
                }
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw Self.makeError("timeout waiting for adb push OKAY")
    }

    /// Mở luồng bất kỳ (vd: `shell:CLASSPATH=... app_process ...` hoặc `localabstract:scrcpy`)
    func writeChannelData(destination: String, timeout: TimeInterval = 10) async throws -> (write: (Data) -> Void, close: () -> Void) {
        let stream = try await openStream(destination, timeout: timeout)
        let writeFn: (Data) -> Void = { [weak self] data in
            guard let self, self.isConnected, !stream.closed else { return }
            Task {
                try? await self.sendPacket(
                    command: Self.cmdWRTE,
                    arg0: stream.localId,
                    arg1: stream.remoteId,
                    payload: data
                )
            }
        }
        let closeFn: () -> Void = { [weak self] in
            guard let self else { return }
            Task { await self.closeStream(stream) }
        }
        return (writeFn, closeFn)
    }

    func openStreamingChannel(
        destination: String,
        timeout: TimeInterval = 10,
        onData: @escaping (Data) -> Void,
        onClose: (() -> Void)? = nil
    ) async throws -> () -> Void {
        let stream = try await openStream(destination, timeout: timeout)
        stream.onData = onData
        stream.onClose = onClose
        return { [weak self] in
            guard let self else { return }
            Task { await self.closeStream(stream) }
        }
    }

    func close() {
        readerTask?.cancel()
        readerTask = nil
        closeAllStreams(error: Self.makeError("Kết nối đã đóng."))
        connection?.cancel()
        connection = nil
        readBuffer.removeAll(keepingCapacity: false)
    }

    // MARK: - Low-level TCP Transport

    private func waitReady(_ conn: NWConnection, timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let lock = NSLock()
            var finished = false
            func finish(_ result: Result<Void, Error>) {
                lock.lock()
                guard !finished else {
                    lock.unlock()
                    return
                }
                finished = true
                lock.unlock()
                continuation.resume(with: result)
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(.success(()))
                case .failed(let error):
                    finish(.failure(error))
                case .cancelled:
                    finish(.failure(Self.makeError("Kết nối đã bị hủy.")))
                default:
                    break
                }
            }

            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                finish(.failure(Self.makeError("failed to connect to '\(self.host):\(self.port)': timeout")))
            }
        }
    }

    private func sendPacket(command: UInt32, arg0: UInt32, arg1: UInt32, payload: Data) async throws {
        guard let conn = connection else {
            throw Self.makeError("Kết nối TCP đã đóng.")
        }

        let checksum = payload.reduce(UInt32(0)) { $0 &+ UInt32($1) }
        let magic = command ^ 0xFFFFFFFF

        var packet = Data(capacity: 24 + payload.count)
        packet.appendLittleEndian(command)
        packet.appendLittleEndian(arg0)
        packet.appendLittleEndian(arg1)
        packet.appendLittleEndian(UInt32(payload.count))
        packet.appendLittleEndian(checksum)
        packet.appendLittleEndian(magic)
        packet.append(payload)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            conn.send(content: packet, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            })
        }
    }

    private func readPacket(timeout: TimeInterval) async throws -> Packet {
        let header = try await readExact(count: 24, timeout: timeout)
        let command = header.readUInt32LE(at: 0)
        let arg0 = header.readUInt32LE(at: 4)
        let arg1 = header.readUInt32LE(at: 8)
        let length = Int(header.readUInt32LE(at: 12))

        if length > 4 * 1024 * 1024 {
            throw Self.makeError("Gói ADB vượt giới hạn kích thước (\(length) bytes).")
        }

        let payload = length > 0 ? try await readExact(count: length, timeout: timeout) : Data()
        return Packet(command: command, arg0: arg0, arg1: arg1, payload: payload)
    }

    private func readExact(count: Int, timeout: TimeInterval) async throws -> Data {
        guard let conn = connection else {
            throw Self.makeError("Kết nối TCP đã đóng.")
        }

        let deadline = Date().addingTimeInterval(timeout)
        while readBuffer.count < count {
            let remaining = max(0.5, deadline.timeIntervalSinceNow)
            let chunk = try await receiveOnce(conn: conn, minLength: 1, maxLength: 256 * 1024, timeout: remaining)
            if chunk.isEmpty {
                throw Self.makeError("Kết nối bị đóng bởi thiết bị từ xa.")
            }
            readBuffer.append(chunk)
        }
        let result = readBuffer.prefix(count)
        let out = Data(result)
        readBuffer.removeFirst(count)
        return out
    }

    private func receiveOnce(conn: NWConnection, minLength: Int, maxLength: Int, timeout: TimeInterval) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            let lock = NSLock()
            var finished = false
            func finish(_ result: Result<Data, Error>) {
                lock.lock()
                guard !finished else {
                    lock.unlock()
                    return
                }
                finished = true
                lock.unlock()
                continuation.resume(with: result)
            }

            conn.receive(minimumIncompleteLength: minLength, maximumLength: maxLength) { data, _, isComplete, error in
                if let error {
                    finish(.failure(error))
                } else if let data, !data.isEmpty {
                    finish(.success(data))
                } else if isComplete {
                    finish(.success(Data()))
                } else {
                    finish(.failure(Self.makeError("Không nhận được dữ liệu từ Box.")))
                }
            }

            queue.asyncAfter(deadline: .now() + timeout) {
                finish(.failure(Self.makeError("timeout")))
            }
        }
    }

    // MARK: - ADB RSA-2048 Auth & Montgomery Math

    private func signToken(_ token: Data) throws -> Data {
        var digestInfo = Data(Self.sha1DigestInfoPrefix)
        digestInfo.append(token)

        var error: Unmanaged<CFError>?
        guard let signed = SecKeyCreateSignature(
            privateKey,
            .rsaSignatureRaw,
            digestInfo as CFData,
            &error
        ) as Data? else {
            throw error?.takeRetainedValue() ?? Self.makeError("Không ký được khóa RSA ADB.")
        }
        return signed
    }

    private func encodeAndroidRSAPublicKey(comment: String) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let rawKey = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            throw error?.takeRetainedValue() ?? Self.makeError("Không đọc được public key RSA.")
        }

        let (modulusBE, exponent) = try parsePKCS1RSAPublicKey(rawKey)
        let modulusBytes = trimLeadingZeros(modulusBE)
        guard modulusBytes.count == 256 else {
            throw Self.makeError("Khóa RSA ADB phải là 2048-bit (nhận \(modulusBytes.count * 8)-bit).")
        }

        let nWords = bytesBEToWordsLE(modulusBytes, wordCount: 64)
        let n0inv = computeN0Inv(nWords[0])
        let rrWords = computeRR(modulusWordsLE: nWords)

        var structBytes = Data(capacity: 524)
        structBytes.appendLittleEndian(UInt32(64))
        structBytes.appendLittleEndian(n0inv)
        for w in nWords { structBytes.appendLittleEndian(w) }
        for w in rrWords { structBytes.appendLittleEndian(w) }
        structBytes.appendLittleEndian(exponent)

        let line = "\(structBytes.base64EncodedString()) \(comment)\0"
        return Data(line.utf8)
    }

    private func parsePKCS1RSAPublicKey(_ der: Data) throws -> (modulus: [UInt8], exponent: UInt32) {
        let bytes = [UInt8](der)
        var idx = 0

        func readByte() throws -> UInt8 {
            guard idx < bytes.count else { throw Self.makeError("DER RSA key bị cắt ngắn.") }
            let b = bytes[idx]; idx += 1; return b
        }

        func readLength() throws -> Int {
            let first = Int(try readByte())
            if first < 0x80 { return first }
            let count = first & 0x7F
            var len = 0
            for _ in 0..<count { len = (len << 8) | Int(try readByte()) }
            return len
        }

        guard try readByte() == 0x30 else { throw Self.makeError("Invalid RSA SEQUENCE") }
        _ = try readLength()
        guard try readByte() == 0x02 else { throw Self.makeError("Invalid RSA modulus INTEGER") }
        let modLen = try readLength()
        guard idx + modLen <= bytes.count else { throw Self.makeError("Invalid RSA modulus length") }
        let modBytes = Array(bytes[idx..<(idx + modLen)])
        idx += modLen

        guard try readByte() == 0x02 else { throw Self.makeError("Invalid RSA exponent INTEGER") }
        let expLen = try readLength()
        guard idx + expLen <= bytes.count else { throw Self.makeError("Invalid RSA exponent length") }
        var exp: UInt32 = 0
        for i in 0..<expLen {
            exp = (exp << 8) | UInt32(bytes[idx + i])
        }
        return (modBytes, exp)
    }

    private func trimLeadingZeros(_ bytes: [UInt8]) -> [UInt8] {
        var i = 0
        while i < bytes.count && bytes[i] == 0 { i += 1 }
        return Array(bytes[i...])
    }

    private func bytesBEToWordsLE(_ bytes: [UInt8], wordCount: Int) -> [UInt32] {
        var words = [UInt32](repeating: 0, count: wordCount)
        let n = bytes.count
        for w in 0..<wordCount {
            var val: UInt32 = 0
            for b in 0..<4 {
                let pos = n - 1 - (w * 4 + b)
                if pos >= 0 {
                    val |= UInt32(bytes[pos]) << (8 * b)
                }
            }
            words[w] = val
        }
        return words
    }

    private func computeN0Inv(_ n0: UInt32) -> UInt32 {
        var x: UInt32 = 1
        for _ in 0..<32 {
            x = x &* (2 &- n0 &* x)
        }
        return 0 &- x
    }

    private func computeRR(modulusWordsLE n: [UInt32]) -> [UInt32] {
        let wordCount = n.count
        var r = [UInt32](repeating: 0, count: wordCount)
        r[0] = 1
        for _ in 0..<4096 {
            r = doubleMod(r, mod: n)
        }
        return r
    }

    private func doubleMod(_ a: [UInt32], mod m: [UInt32]) -> [UInt32] {
        var out = [UInt32](repeating: 0, count: a.count)
        var carry: UInt64 = 0
        for i in 0..<a.count {
            let v = (UInt64(a[i]) << 1) | carry
            out[i] = UInt32(truncatingIfNeeded: v)
            carry = v >> 32
        }
        if carry != 0 || compareLE(out, m) >= 0 {
            var borrow: Int64 = 0
            for i in 0..<out.count {
                let diff = Int64(out[i]) - Int64(m[i]) - borrow
                if diff < 0 {
                    out[i] = UInt32(diff + (1 << 32))
                    borrow = 1
                } else {
                    out[i] = UInt32(diff)
                    borrow = 0
                }
            }
        }
        return out
    }

    private func compareLE(_ a: [UInt32], _ b: [UInt32]) -> Int {
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            if a[i] != b[i] { return a[i] > b[i] ? 1 : -1 }
        }
        return 0
    }

    private static func makeError(_ message: String) -> NSError {
        NSError(domain: "ADBBOX.DirectADB", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private extension Data {
    mutating func appendLittleEndian(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        var value: UInt32 = 0
        _ = Swift.withUnsafeMutableBytes(of: &value) { dest in
            copyBytes(to: dest, from: offset..<(offset + 4))
        }
        return UInt32(littleEndian: value)
    }
}
