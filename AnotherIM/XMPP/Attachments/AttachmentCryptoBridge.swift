import AnotherXMPPC
#if canImport(Darwin)
import Darwin
#endif
import Foundation

enum AttachmentPlainSource: Sendable {
    case data(Data)
    case file(URL, securityScoped: Bool)
}

struct AttachmentCryptoMaterial: Sendable {
    let key: Data
    let iv: Data
    let plainByteCount: Int64
    let cipherByteCount: Int64
    let plainSHA256: Data
    let cipherSHA256: Data
}

enum AttachmentCryptoBridge {
    static func encrypt(
        source: AttachmentPlainSource,
        destinationURL: URL
    ) throws -> AttachmentCryptoMaterial {
        let accessURL: URL?
        let sourceContext: AttachmentReadContext
        switch source {
        case .data(let data):
            accessURL = nil
            sourceContext = AttachmentReadContext(data: data)

        case .file(let url, let securityScoped):
            let accessed = securityScoped && url.startAccessingSecurityScopedResource()
            accessURL = accessed ? url : nil
            sourceContext = try AttachmentReadContext(fileURL: url)
        }
        defer {
            accessURL?.stopAccessingSecurityScopedResource()
        }

        let sinkContext = try AttachmentFileSinkContext(destinationURL: destinationURL)
        var key = [UInt8](repeating: 0, count: Int(AXC_ATTACHMENT_KEY_SIZE))
        var iv = [UInt8](repeating: 0, count: Int(AXC_ATTACHMENT_IV_SIZE))
        defer {
            key.withUnsafeMutableBytes { bytes in
                if let address = bytes.baseAddress {
                    memset(address, 0, bytes.count)
                }
            }
            iv.withUnsafeMutableBytes { bytes in
                if let address = bytes.baseAddress {
                    memset(address, 0, bytes.count)
                }
            }
        }
        try key.withUnsafeMutableBufferPointer { keyBuffer in
            try iv.withUnsafeMutableBufferPointer { ivBuffer in
                try checkXMPP(axc_attachment_crypto_generate(
                    keyBuffer.baseAddress,
                    ivBuffer.baseAddress
                ))
            }
        }

        var result = axc_attachment_crypto_result_t()
        var sourceValue = axc_attachment_source_t(
            context: Unmanaged.passUnretained(sourceContext).toOpaque(),
            read: attachmentReadCallback
        )
        var sinkValue = axc_attachment_sink_t(
            context: Unmanaged.passUnretained(sinkContext).toOpaque(),
            write: attachmentWriteFileCallback,
            commit: attachmentCommitFileCallback,
            abort: attachmentAbortFileCallback
        )
        let code = key.withUnsafeBufferPointer { keyBuffer in
            iv.withUnsafeBufferPointer { ivBuffer in
                axc_attachment_crypto_encrypt(
                    &sourceValue,
                    &sinkValue,
                    keyBuffer.baseAddress,
                    ivBuffer.baseAddress,
                    &result
                )
            }
        }
        try checkXMPP(code)
        return AttachmentCryptoMaterial(
            key: Data(key),
            iv: Data(iv),
            plainByteCount: result.plain_size,
            cipherByteCount: result.cipher_size,
            plainSHA256: fixedCryptoData(result.plain_sha256),
            cipherSHA256: fixedCryptoData(result.cipher_sha256)
        )
    }

    static func decrypt(
        sourceURL: URL,
        attachment: AttachmentSnapshot,
        maximumPlainByteCount: Int64? = nil
    ) throws -> AttachmentContent {
        try decrypt(
            sourceContext: AttachmentReadContext(fileURL: sourceURL),
            attachment: attachment,
            maximumPlainByteCount: maximumPlainByteCount
        )
    }

    static func decrypt(
        ciphertext: Data,
        attachment: AttachmentSnapshot,
        maximumPlainByteCount: Int64? = nil
    ) throws -> AttachmentContent {
        try decrypt(
            sourceContext: AttachmentReadContext(data: ciphertext),
            attachment: attachment,
            maximumPlainByteCount: maximumPlainByteCount
        )
    }

    private static func decrypt(
        sourceContext: AttachmentReadContext,
        attachment: AttachmentSnapshot,
        maximumPlainByteCount: Int64?
    ) throws -> AttachmentContent {
        guard
            attachment.canDecrypt,
            let key = attachment.key,
            let iv = attachment.iv
        else {
            throw XMPPError.from(code: AXC_ERROR_INVALID_ARGUMENT)
        }

        let sinkContext = AttachmentDataSinkContext(maximumByteCount: maximumPlainByteCount)
        var sourceValue = axc_attachment_source_t(
            context: Unmanaged.passUnretained(sourceContext).toOpaque(),
            read: attachmentReadCallback
        )
        var sinkValue = axc_attachment_sink_t(
            context: Unmanaged.passUnretained(sinkContext).toOpaque(),
            write: attachmentWriteDataCallback,
            commit: attachmentCommitDataCallback,
            abort: attachmentAbortDataCallback
        )
        var result = axc_attachment_crypto_result_t()

        var plainHash = attachment.plainSHA256.map(Array.init) ?? []
        var cipherHash = attachment.cipherSHA256.map(Array.init) ?? []
        let code = key.withUnsafeBytes { keyBytes in
            iv.withUnsafeBytes { ivBytes in
                plainHash.withUnsafeMutableBufferPointer { plainHashBuffer in
                    cipherHash.withUnsafeMutableBufferPointer { cipherHashBuffer in
                        var expectation = axc_attachment_crypto_expectation_t(
                            plain_size: attachment.plainByteCount,
                            cipher_size: attachment.cipherByteCount,
                            plain_sha256: plainHashBuffer.isEmpty ? nil : plainHashBuffer.baseAddress,
                            cipher_sha256: cipherHashBuffer.isEmpty ? nil : cipherHashBuffer.baseAddress
                        )
                        return axc_attachment_crypto_decrypt(
                            &sourceValue,
                            &sinkValue,
                            keyBytes.bindMemory(to: UInt8.self).baseAddress,
                            ivBytes.bindMemory(to: UInt8.self).baseAddress,
                            &expectation,
                            &result
                        )
                    }
                }
            }
        }
        try checkXMPP(code)
        guard let data = sinkContext.takeCommittedData() else {
            throw XMPPError.from(code: AXC_ERROR_INTERNAL)
        }
        let mediaType = AttachmentMediaInspector.mediaType(
            for: data,
            declared: AttachmentMetadata.mediaType(for: attachment)
        )
        return AttachmentContent(
            data: data,
            name: AttachmentMediaInspector.name(
                for: attachment,
                mediaType: mediaType
            ),
            mediaType: mediaType
        )
    }
}

func attachmentDetachedValue<Value: Sendable>(
    priority: TaskPriority,
    operation: @escaping @Sendable () throws -> Value
) async throws -> Value {
    let task = Task.detached(priority: priority) {
        try operation()
    }
    return try await withTaskCancellationHandler {
        try await task.value
    } onCancel: {
        task.cancel()
    }
}

private final class AttachmentReadContext {
    private var data: Data?
    private var offset = 0
    private var handle: FileHandle?
    private(set) var lastReadCount = 0

    init(data: Data) {
        self.data = data
    }

    init(fileURL: URL) throws {
        handle = try FileHandle(forReadingFrom: fileURL)
    }

    deinit {
        try? handle?.close()
    }

    func read(into buffer: UnsafeMutablePointer<UInt8>, capacity: Int) -> axc_error_t {
        guard capacity > 0 else { return AXC_ERROR_INVALID_ARGUMENT }
        guard !Task.isCancelled else { return AXC_ERROR_INTERRUPTED }
        lastReadCount = 0
        do {
            let chunk: Data
            if let data {
                guard offset < data.count else { return AXC_OK }
                let count = min(capacity, data.count - offset)
                chunk = data.subdata(in: offset ..< offset + count)
                offset += count
            } else if let handle {
                chunk = try handle.read(upToCount: capacity) ?? Data()
            } else {
                return AXC_ERROR_INTERNAL
            }
            chunk.copyBytes(to: buffer, count: chunk.count)
            lastReadCount = chunk.count
            return AXC_OK
        } catch {
            return AXC_ERROR_INTERNAL
        }
    }
}

private final class AttachmentFileSinkContext {
    private let destinationURL: URL
    private let temporaryURL: URL
    private var handle: FileHandle?
    private var finished = false

    init(destinationURL: URL) throws {
        self.destinationURL = destinationURL
        temporaryURL = destinationURL
            .deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString.lowercased()).part")
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        let descriptor = open(
            temporaryURL.path,
            O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW,
            S_IRUSR | S_IWUSR
        )
        guard descriptor >= 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: temporaryURL.path
            )
        } catch {
            try? handle?.close()
            handle = nil
            unlink(temporaryURL.path)
            throw error
        }
    }

    deinit {
        abort()
    }

    func write(_ bytes: UnsafePointer<UInt8>, count: Int) -> axc_error_t {
        guard !finished, let handle else { return AXC_ERROR_CLOSED }
        guard !Task.isCancelled else { return AXC_ERROR_INTERRUPTED }
        do {
            try handle.write(contentsOf: Data(bytes: bytes, count: count))
            return AXC_OK
        } catch {
            return AXC_ERROR_INTERNAL
        }
    }

    func commit() -> axc_error_t {
        guard !finished, let handle else { return AXC_ERROR_CLOSED }
        guard !Task.isCancelled else { return AXC_ERROR_INTERRUPTED }
        var installed = false
        do {
            try handle.synchronize()
            try handle.close()
            self.handle = nil
            guard rename(temporaryURL.path, destinationURL.path) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
            installed = true
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: destinationURL.path
            )
            finished = true
            return AXC_OK
        } catch {
            unlink(installed ? destinationURL.path : temporaryURL.path)
            finished = true
            return AXC_ERROR_INTERNAL
        }
    }

    func abort() {
        guard !finished else { return }
        try? handle?.close()
        handle = nil
        unlink(temporaryURL.path)
        finished = true
    }
}

private final class AttachmentDataSinkContext {
    private let maximumByteCount: Int64?
    private var data = Data()
    private var committed = false

    init(maximumByteCount: Int64?) {
        self.maximumByteCount = maximumByteCount
    }

    func write(_ bytes: UnsafePointer<UInt8>, count: Int) -> axc_error_t {
        guard count >= 0 else { return AXC_ERROR_INVALID_ARGUMENT }
        guard !Task.isCancelled else { return AXC_ERROR_INTERRUPTED }
        if let maximumByteCount {
            let remaining = maximumByteCount - Int64(data.count)
            guard remaining >= 0, Int64(count) <= remaining else {
                return AXC_ERROR_BUFFER_TOO_SMALL
            }
        }
        data.append(bytes, count: count)
        return AXC_OK
    }

    func commit() -> axc_error_t {
        guard !Task.isCancelled else { return AXC_ERROR_INTERRUPTED }
        committed = true
        return AXC_OK
    }

    func abort() {
        data.resetBytes(in: data.startIndex ..< data.endIndex)
        data.removeAll(keepingCapacity: false)
        committed = false
    }

    func takeCommittedData() -> Data? {
        guard committed else { return nil }
        defer {
            data.removeAll(keepingCapacity: false)
            committed = false
        }
        return data
    }
}

private let attachmentReadCallback: axc_attachment_read_fn = { context, buffer, capacity, length in
    guard let context, let buffer, let length else { return AXC_ERROR_INVALID_ARGUMENT }
    length.pointee = 0
    let reader = Unmanaged<AttachmentReadContext>
        .fromOpaque(context)
        .takeUnretainedValue()
    let code = reader.read(into: buffer, capacity: capacity)
    if code == AXC_OK {
        length.pointee = reader.lastReadCount
    }
    return code
}

private let attachmentWriteFileCallback: axc_attachment_write_fn = { context, buffer, length in
    guard let context, let buffer else { return AXC_ERROR_INVALID_ARGUMENT }
    return Unmanaged<AttachmentFileSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .write(buffer, count: length)
}

private let attachmentCommitFileCallback: axc_attachment_commit_fn = { context in
    guard let context else { return AXC_ERROR_INVALID_ARGUMENT }
    return Unmanaged<AttachmentFileSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .commit()
}

private let attachmentAbortFileCallback: axc_attachment_abort_fn = { context in
    guard let context else { return }
    Unmanaged<AttachmentFileSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .abort()
}

private let attachmentWriteDataCallback: axc_attachment_write_fn = { context, buffer, length in
    guard let context, let buffer else { return AXC_ERROR_INVALID_ARGUMENT }
    return Unmanaged<AttachmentDataSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .write(buffer, count: length)
}

private let attachmentCommitDataCallback: axc_attachment_commit_fn = { context in
    guard let context else { return AXC_ERROR_INVALID_ARGUMENT }
    return Unmanaged<AttachmentDataSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .commit()
}

private let attachmentAbortDataCallback: axc_attachment_abort_fn = { context in
    guard let context else { return }
    Unmanaged<AttachmentDataSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .abort()
}

private func fixedCryptoData<T>(_ value: T) -> Data {
    var copy = value
    return withUnsafeBytes(of: &copy) { Data($0) }
}
