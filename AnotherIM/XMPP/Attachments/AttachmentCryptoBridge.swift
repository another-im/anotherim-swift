import AnotherXMPPC
#if canImport(Darwin)
    import Darwin
#endif
import Foundation

enum AttachmentPlainSource {
    case data(Data)
    case file(URL, securityScoped: Bool)
}

struct AttachmentCryptoMetadata {
    let name: String
    let mediaType: String
    let durationMilliseconds: Int64
    let width: UInt32
    let height: UInt32
}

struct AttachmentCryptoMaterial {
    let attachmentID: String?
    let plainByteCount: Int64
    let cipherByteCount: Int64
    let cipherSHA256: Data
}

enum AttachmentCryptoBridge {
    static func encryptOriginal(
        client: OpaquePointer,
        source: AttachmentPlainSource,
        metadata: AttachmentCryptoMetadata,
        destinationURL: URL
    ) throws -> AttachmentCryptoMaterial {
        let sourceContext = try AttachmentReadContext(source: source)
        defer { sourceContext.stopAccessingSecurityScopedResource() }
        let sinkContext = try AttachmentFileSinkContext(destinationURL: destinationURL)
        var sourceValue = sourceContext.cValue
        var sinkValue = sinkContext.cValue
        var storageInfo = axc_attachment_storage_info_t()
        let code = metadata.name.withCString { name in
            metadata.mediaType.withCString { mediaType in
                var metadataValue = axc_attachment_metadata_t(
                    name: name,
                    media_type: mediaType,
                    disposition: AXC_ATTACHMENT_PUBLIC_DISPOSITION_ATTACHMENT,
                    duration_ms: metadata.durationMilliseconds,
                    width: metadata.width,
                    height: metadata.height,
                    has_duration: metadata.durationMilliseconds >= 0,
                    has_width: metadata.width > 0,
                    has_height: metadata.height > 0
                )
                return axc_client_attachment_encrypt(
                    client,
                    AXC_ATTACHMENT_ASSET_ORIGINAL,
                    nil,
                    &metadataValue,
                    &sourceValue,
                    &sinkValue,
                    &storageInfo
                )
            }
        }
        try checkXMPP(code)
        guard let attachmentID = fixedCString(storageInfo.attachment_id) else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        return AttachmentCryptoMaterial(
            attachmentID: attachmentID,
            plainByteCount: sourceContext.totalReadCount,
            cipherByteCount: Int64(storageInfo.cipher_size),
            cipherSHA256: fixedCryptoData(
                storageInfo.cipher_sha256,
                count: Int(AXC_ATTACHMENT_PUBLIC_HASH_SIZE)
            )
        )
    }

    static func encryptPreview(
        client: OpaquePointer,
        attachmentID: String,
        data: Data,
        destinationURL: URL
    ) throws -> AttachmentCryptoMaterial {
        let sourceContext = AttachmentReadContext(data: data)
        let sinkContext = try AttachmentFileSinkContext(destinationURL: destinationURL)
        var sourceValue = sourceContext.cValue
        var sinkValue = sinkContext.cValue
        var storageInfo = axc_attachment_storage_info_t()
        let code = attachmentID.withCString { attachmentID in
            axc_client_attachment_encrypt(
                client,
                AXC_ATTACHMENT_ASSET_PREVIEW,
                attachmentID,
                nil,
                &sourceValue,
                &sinkValue,
                &storageInfo
            )
        }
        try checkXMPP(code)
        return AttachmentCryptoMaterial(
            attachmentID: nil,
            plainByteCount: sourceContext.totalReadCount,
            cipherByteCount: Int64(storageInfo.cipher_size),
            cipherSHA256: fixedCryptoData(
                storageInfo.cipher_sha256,
                count: Int(AXC_ATTACHMENT_PUBLIC_HASH_SIZE)
            )
        )
    }

    static func encryptWirePreview(
        client: OpaquePointer,
        attachmentID: String,
        destinationURL: URL
    ) throws -> AttachmentCryptoMaterial {
        let sinkContext = try AttachmentFileSinkContext(destinationURL: destinationURL)
        var sinkValue = sinkContext.cValue
        var storageInfo = axc_attachment_storage_info_t()
        let code = attachmentID.withCString { attachmentID in
            axc_client_attachment_encrypt_wire_preview(
                client,
                attachmentID,
                &sinkValue,
                &storageInfo
            )
        }
        try checkXMPP(code)
        return AttachmentCryptoMaterial(
            attachmentID: nil,
            plainByteCount: -1,
            cipherByteCount: Int64(storageInfo.cipher_size),
            cipherSHA256: fixedCryptoData(
                storageInfo.cipher_sha256,
                count: Int(AXC_ATTACHMENT_PUBLIC_HASH_SIZE)
            )
        )
    }

    static func decrypt(
        client: OpaquePointer,
        sourceURL: URL,
        attachmentID: String,
        asset: axc_attachment_asset_t,
        maximumPlainByteCount: Int64
    ) throws -> Data {
        let sourceContext = try AttachmentReadContext(fileURL: sourceURL)
        return try decrypt(
            client: client,
            sourceContext: sourceContext,
            attachmentID: attachmentID,
            asset: asset,
            maximumPlainByteCount: maximumPlainByteCount
        )
    }

    static func decrypt(
        client: OpaquePointer,
        ciphertext: Data,
        attachmentID: String,
        asset: axc_attachment_asset_t,
        maximumPlainByteCount: Int64
    ) throws -> Data {
        try decrypt(
            client: client,
            sourceContext: AttachmentReadContext(data: ciphertext),
            attachmentID: attachmentID,
            asset: asset,
            maximumPlainByteCount: maximumPlainByteCount
        )
    }

    private static func decrypt(
        client: OpaquePointer,
        sourceContext: AttachmentReadContext,
        attachmentID: String,
        asset: axc_attachment_asset_t,
        maximumPlainByteCount: Int64
    ) throws -> Data {
        let sinkContext = AttachmentDataSinkContext(maximumByteCount: maximumPlainByteCount)
        var sourceValue = sourceContext.cValue
        var sinkValue = sinkContext.cValue
        let code = attachmentID.withCString { attachmentID in
            axc_client_attachment_decrypt(
                client,
                attachmentID,
                asset,
                &sourceValue,
                &sinkValue
            )
        }
        try checkXMPP(code)
        guard let data = sinkContext.takeCommittedData() else {
            throw XMPPError.from(code: AXC_STATUS_INTERNAL)
        }
        return data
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
    private var securityScopedURL: URL?
    private(set) var lastReadCount = 0
    private(set) var totalReadCount: Int64 = 0

    var cValue: axc_attachment_public_source_t {
        axc_attachment_public_source_t(
            context: Unmanaged.passUnretained(self).toOpaque(),
            read: attachmentReadCallback
        )
    }

    convenience init(source: AttachmentPlainSource) throws {
        switch source {
        case .data(let data):
            self.init(data: data)

        case .file(let url, let securityScoped):
            try self.init(fileURL: url)
            if securityScoped, url.startAccessingSecurityScopedResource() {
                securityScopedURL = url
            }
        }
    }

    init(data: Data) {
        self.data = data
    }

    init(fileURL: URL) throws {
        handle = try FileHandle(forReadingFrom: fileURL)
    }

    deinit {
        try? handle?.close()
        stopAccessingSecurityScopedResource()
    }

    func stopAccessingSecurityScopedResource() {
        securityScopedURL?.stopAccessingSecurityScopedResource()
        securityScopedURL = nil
    }

    func read(into buffer: UnsafeMutablePointer<UInt8>, capacity: Int) -> axc_status_t {
        guard capacity > 0 else { return AXC_STATUS_INVALID_ARGUMENT }
        guard !Task.isCancelled else { return AXC_STATUS_INTERRUPTED }
        lastReadCount = 0
        do {
            let chunk: Data
            if let data {
                guard offset < data.count else { return AXC_STATUS_OK }
                let count = min(capacity, data.count - offset)
                chunk = data.subdata(in: offset ..< offset + count)
                offset += count
            } else if let handle {
                chunk = try handle.read(upToCount: capacity) ?? Data()
            } else {
                return AXC_STATUS_INTERNAL
            }
            chunk.copyBytes(to: buffer, count: chunk.count)
            lastReadCount = chunk.count
            totalReadCount += Int64(chunk.count)
            return AXC_STATUS_OK
        } catch {
            return AXC_STATUS_INTERNAL
        }
    }
}

private final class AttachmentFileSinkContext {
    private let destinationURL: URL
    private let temporaryURL: URL
    private var handle: FileHandle?
    private var finished = false

    var cValue: axc_attachment_public_sink_t {
        axc_attachment_public_sink_t(
            context: Unmanaged.passUnretained(self).toOpaque(),
            write: attachmentWriteFileCallback,
            commit: attachmentCommitFileCallback,
            abort: attachmentAbortFileCallback
        )
    }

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
            try attachmentProtectFile(temporaryURL)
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

    func write(_ bytes: UnsafePointer<UInt8>, count: Int) -> axc_status_t {
        guard !finished, let handle else { return AXC_STATUS_CLOSED }
        guard !Task.isCancelled else { return AXC_STATUS_INTERRUPTED }
        do {
            try handle.write(contentsOf: Data(bytes: bytes, count: count))
            return AXC_STATUS_OK
        } catch {
            return AXC_STATUS_INTERNAL
        }
    }

    func commit() -> axc_status_t {
        guard !finished, let handle else { return AXC_STATUS_CLOSED }
        guard !Task.isCancelled else { return AXC_STATUS_INTERRUPTED }
        do {
            try handle.synchronize()
            try handle.close()
            self.handle = nil
            guard rename(temporaryURL.path, destinationURL.path) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
            finished = true
            return AXC_STATUS_OK
        } catch {
            unlink(temporaryURL.path)
            finished = true
            return AXC_STATUS_INTERNAL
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
    private let maximumByteCount: Int64
    private var data = Data()
    private var committed = false

    var cValue: axc_attachment_public_sink_t {
        axc_attachment_public_sink_t(
            context: Unmanaged.passUnretained(self).toOpaque(),
            write: attachmentWriteDataCallback,
            commit: attachmentCommitDataCallback,
            abort: attachmentAbortDataCallback
        )
    }

    init(maximumByteCount: Int64) {
        self.maximumByteCount = maximumByteCount
    }

    func write(_ bytes: UnsafePointer<UInt8>, count: Int) -> axc_status_t {
        guard count >= 0 else { return AXC_STATUS_INVALID_ARGUMENT }
        guard !Task.isCancelled else { return AXC_STATUS_INTERRUPTED }
        let remaining = maximumByteCount - Int64(data.count)
        guard remaining >= 0, Int64(count) <= remaining else {
            return AXC_STATUS_BUFFER_TOO_SMALL
        }
        data.append(bytes, count: count)
        return AXC_STATUS_OK
    }

    func commit() -> axc_status_t {
        guard !Task.isCancelled else { return AXC_STATUS_INTERRUPTED }
        committed = true
        return AXC_STATUS_OK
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

private let attachmentReadCallback: axc_attachment_public_read_fn = { context, buffer, capacity, length in
    guard let context, let buffer, let length else { return AXC_STATUS_INVALID_ARGUMENT }
    length.pointee = 0
    let reader = Unmanaged<AttachmentReadContext>
        .fromOpaque(context)
        .takeUnretainedValue()
    let code = reader.read(into: buffer, capacity: capacity)
    if code == AXC_STATUS_OK {
        length.pointee = reader.lastReadCount
    }
    return code
}

private let attachmentWriteFileCallback: axc_attachment_public_write_fn = { context, buffer, length in
    guard let context, let buffer else { return AXC_STATUS_INVALID_ARGUMENT }
    return Unmanaged<AttachmentFileSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .write(buffer, count: length)
}

private let attachmentCommitFileCallback: axc_attachment_public_commit_fn = { context in
    guard let context else { return AXC_STATUS_INVALID_ARGUMENT }
    return Unmanaged<AttachmentFileSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .commit()
}

private let attachmentAbortFileCallback: axc_attachment_public_abort_fn = { context in
    guard let context else { return }
    Unmanaged<AttachmentFileSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .abort()
}

private let attachmentWriteDataCallback: axc_attachment_public_write_fn = { context, buffer, length in
    guard let context, let buffer else { return AXC_STATUS_INVALID_ARGUMENT }
    return Unmanaged<AttachmentDataSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .write(buffer, count: length)
}

private let attachmentCommitDataCallback: axc_attachment_public_commit_fn = { context in
    guard let context else { return AXC_STATUS_INVALID_ARGUMENT }
    return Unmanaged<AttachmentDataSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .commit()
}

private let attachmentAbortDataCallback: axc_attachment_public_abort_fn = { context in
    guard let context else { return }
    Unmanaged<AttachmentDataSinkContext>
        .fromOpaque(context)
        .takeUnretainedValue()
        .abort()
}

private func fixedCString<T>(_ value: T) -> String? {
    var copy = value
    return withUnsafeBytes(of: &copy) { bytes in
        let data = Data(bytes)
        guard let end = data.firstIndex(of: 0), end > data.startIndex else { return nil }
        return String(data: data[..<end], encoding: .utf8)
    }
}

private func fixedCryptoData<T>(_ value: T, count: Int) -> Data {
    var copy = value
    return withUnsafeBytes(of: &copy) { Data($0.prefix(count)) }
}

private func attachmentProtectFile(_ url: URL) throws {
    try FileManager.default.setAttributes(
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
        ofItemAtPath: url.path
    )
}
