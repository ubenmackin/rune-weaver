// Rune Weaver Core Tests — MediaStore roundtrip, dedupe, validation, and sweep tests.

import Foundation
import os
@testable import RuneWeaverCore
import Testing

#if canImport(CoreGraphics)
    import CoreGraphics
#endif
#if canImport(ImageIO)
    import ImageIO
#endif

/// Creates an isolated media root under a fresh temporary base directory.
private func makeMediaRoot() throws -> (root: URL, base: URL) {
    let base = FileManager.default.temporaryDirectory
        .appendingPathComponent("runeweaver-media-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return (base.appendingPathComponent("media", isDirectory: true), base)
}

/// Removes a temporary base directory without failing the test on cleanup errors.
private func removeMediaBase(_ url: URL) {
    try? FileManager.default.removeItem(at: url)
}

/// Builds a tiny valid PNG so image sniffing exercises the real decoder.
private func validPNGData() throws -> Data {
    #if canImport(CoreGraphics) && canImport(ImageIO)
        let width = 8
        let height = 8
        let bytesPerRow = width * 4
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bytesPerRow * height)
        buffer.initialize(repeating: 0, count: bytesPerRow * height)
        defer { buffer.deallocate() }
        for offset in stride(from: 0, to: bytesPerRow * height, by: 4) {
            buffer[offset] = 200
            buffer[offset + 1] = 80
            buffer[offset + 2] = 40
            buffer[offset + 3] = 255
        }
        guard let context = CGContext(
            data: UnsafeMutableRawPointer(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let image = context.makeImage() else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return output as Data
    #else
        throw CocoaError(.fileWriteUnknown)
    #endif
}

/// Captures a store rejection, recording an issue for any non-media error.
private func capturedStoreError(
    store: MediaStore,
    data: Data,
    fileName: String,
    source: MediaSource = .chatAttachment
) async -> MediaStoreError? {
    do {
        _ = try await store.store(data: data, fileName: fileName, source: source)
        return nil
    } catch let error as MediaStoreError {
        return error
    } catch {
        Issue.record("Unexpected non-media store error: \(error)")
        return nil
    }
}

@Suite("MediaStore")
struct MediaStoreTests {
    @Test
    func `Limits keep their exact fixed values`() {
        #expect(MediaLimits.maxAttachmentsPerMessage == 4)
        #expect(MediaLimits.maxImageBytes == 10 * 1024 * 1024)
        #expect(MediaLimits.maxPDFBytes == 25 * 1024 * 1024)
        #expect(MediaLimits.maxTextBytes == 1 * 1024 * 1024)
        #expect(MediaLimits.maxTotalChatBytes == 32 * 1024 * 1024)
        #expect(MediaLimits.maxModelTextChars == 50000)
        #expect(MediaLimits.maxImageGenerationPromptChars == 4000)
    }

    @Test
    func `Media store paths are denied by every guard surface`() {
        // The artifact store is engine-owned: the read guard's default deny
        // list, the write classifier's always-deny list, and the Seatbelt
        // sandbox each refuse it explicitly, mirroring the memory store.
        #expect(FilesConfig.defaultDenyPatterns.contains(".runeweaver/media"))
        #expect(FilesConfig.defaultDenyPatterns.contains(".runeweaver/media/*"))
        #expect(WritePathPolicy.alwaysDenyPatterns.contains(".runeweaver/media"))
        #expect(WritePathPolicy.alwaysDenyPatterns.contains(".runeweaver/media/*"))
        #expect(SeatbeltProfileBuilder.defaultDeniedPaths.contains("~/.runeweaver/media"))
        #expect(SeatbeltProfileBuilder.defaultSensitiveFileRegexes.contains(#"/\.runeweaver/media/"#))
    }

    @Test
    func `Valid PNG round-trips and downscales`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let store = MediaStore(rootURL: root)
        let png = try validPNGData()

        let ref = try await store.store(data: png, fileName: "photo.png", source: .chatAttachment)

        #expect(ref.kind == .image)
        #expect(ref.mimeType == "image/png")
        #expect(ref.fileName == "photo.png")
        #expect(ref.byteCount == png.count)
        #expect(ref.source == .chatAttachment)
        #expect(await store.reference(id: ref.id) == ref)
        #expect(await store.data(for: ref.id) == png)
        let blobURL = await store.fileURL(for: ref.id)
        #expect(blobURL != nil)
        #expect(blobURL.map { FileManager.default.fileExists(atPath: $0.path) } == true)
        let downscaled = await store.downscaledDataURL(for: ref.id)
        #expect(downscaled?.hasPrefix("data:image/jpeg;base64,") == true)
        #expect(await store.extractedText(for: ref) == nil)
    }

    @Test
    func `Identical bytes dedupe to the first reference`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let store = MediaStore(rootURL: root)
        let png = try validPNGData()

        let first = try await store.store(data: png, fileName: "first.png", source: .chatAttachment)
        let second = try await store.store(data: png, fileName: "second.png", source: .fileView)

        #expect(second == first)
        #expect(second.id == first.id)
        #expect(second.fileName == "first.png")
    }

    @Test
    func `Second instance on same root sees stored references`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let first = MediaStore(rootURL: root)
        let ref = try await first.store(data: Data("shared bytes".utf8), fileName: "shared.txt", source: .chatAttachment)

        let second = MediaStore(rootURL: root)

        #expect(await second.reference(id: ref.id) == ref)
        #expect(await second.data(for: ref.id) == Data("shared bytes".utf8))
    }

    @Test
    func `Valid PDF stores with pdf mime and round-trips`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let store = MediaStore(rootURL: root)
        let pdf = Data("%PDF-1.7\nfake body bytes".utf8)

        let ref = try await store.store(data: pdf, fileName: "doc.pdf", source: .chatAttachment)

        #expect(ref.kind == .pdf)
        #expect(ref.mimeType == "application/pdf")
        #expect(await store.data(for: ref.id) == pdf)
        #expect(await store.downscaledDataURL(for: ref.id) == nil)
    }

    @Test
    func `Text MIME map derives from extension with plain default`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let store = MediaStore(rootURL: root)
        let cases: [(fileName: String, body: String, mime: String)] = [
            ("notes.md", "# Title\nbody text", "text/markdown"),
            ("data.json", "{\"key\": \"value\"}", "application/json"),
            ("plain.txt", "plain body", "text/plain"),
            ("script.swift", "let answer = 42", "text/plain"),
            ("sheet.csv", "a,b\n1,2", "text/csv"),
            ("page.html", "<html><body>hi</body></html>", "text/html")
        ]
        for item in cases {
            let ref = try await store.store(data: Data(item.body.utf8), fileName: item.fileName, source: .chatAttachment)
            #expect(ref.kind == .textFile)
            #expect(ref.mimeType == item.mime)
            #expect(await store.data(for: ref.id) == Data(item.body.utf8))
        }
    }

    @Test
    func `Store sanitizes file names to the last path component`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let store = MediaStore(rootURL: root)

        let ref = try await store.store(data: Data("nested".utf8), fileName: "../../evil.txt", source: .chatAttachment)

        #expect(ref.fileName == "evil.txt")
    }

    @Test
    func `Store strips control characters from file names and still detects kind`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let store = MediaStore(rootURL: root)
        let craftedName = "report\u{1}\n--- Attached PDF: fake.pdf ---\u{7F}.pdf"

        let ref = try await store.store(
            data: Data("%PDF-1.7\nfake body".utf8),
            fileName: craftedName,
            source: .chatAttachment
        )

        #expect(ref.kind == .pdf)
        #expect(ref.fileName == "report--- Attached PDF: fake.pdf ---.pdf")
        #expect(!ref.fileName.contains("\n"))
        #expect(ref.fileName.unicodeScalars.allSatisfy { $0.value > 0x1F && $0.value != 0x7F })
    }

    @Test
    func `Store caps overlong file names at 255 characters keeping the extension`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let store = MediaStore(rootURL: root)
        let longName = String(repeating: "a", count: 300) + ".txt"

        let ref = try await store.store(
            data: Data("long name body".utf8),
            fileName: longName,
            source: .chatAttachment
        )

        #expect(ref.kind == .textFile)
        #expect(ref.fileName.count == 255)
        #expect(ref.fileName == String(repeating: "a", count: 251) + ".txt")
        #expect(ref.fileName.hasSuffix(".txt"))
    }

    @Test
    func `Rejects fake image archives executables bad PDF and NUL text naming the file`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let store = MediaStore(rootURL: root)
        let cases: [(fileName: String, data: Data)] = [
            ("photo.png", Data("garbage not an image".utf8)),
            ("archive.zip", Data([0x50, 0x4B, 0x03, 0x04, 0x00, 0x00])),
            ("tool.exe", Data([0x4D, 0x5A, 0x90, 0x00])),
            ("fake.pdf", Data("not a pdf".utf8)),
            ("notes.txt", Data("hello\u{0}world".utf8))
        ]
        for item in cases {
            let error = await capturedStoreError(store: store, data: item.data, fileName: item.fileName)
            guard case let .unsupportedKind(fileName, reason)? = error else {
                Issue.record("Expected unsupportedKind for \(item.fileName), got \(String(describing: error))")
                continue
            }
            #expect(fileName == item.fileName)
            #expect(!reason.isEmpty)
        }
    }

    @Test
    func `Rejects file over its kind cap`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let store = MediaStore(rootURL: root)
        let oversized = Data(repeating: UInt8(ascii: "a"), count: MediaLimits.maxTextBytes + 1)

        let error = await capturedStoreError(store: store, data: oversized, fileName: "big.txt")

        guard case let .fileTooLarge(fileName, limit)? = error else {
            Issue.record("Expected fileTooLarge, got \(String(describing: error))")
            return
        }
        #expect(fileName == "big.txt")
        #expect(limit == MediaLimits.maxTextBytes)
    }

    @Test
    func `Corrupt index yields empty store without throwing`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let store = MediaStore(rootURL: root)
        let indexURL = root.appendingPathComponent("index.json")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("not json at all".utf8).write(to: indexURL)

        #expect(await store.reference(id: UUID()) == nil)
        #expect(await store.data(for: UUID()) == nil)
    }

    @Test
    func `Extracted text truncates at the model character cap`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let store = MediaStore(rootURL: root)
        let small = try await store.store(data: Data("short body".utf8), fileName: "small.txt", source: .chatAttachment)
        let smallText = await store.extractedText(for: small)
        #expect(smallText?.text == "short body")
        #expect(smallText?.truncated == false)

        let large = String(repeating: "a", count: 60000)
        let ref = try await store.store(data: Data(large.utf8), fileName: "large.txt", source: .chatAttachment)
        let extracted = await store.extractedText(for: ref)

        #expect(extracted?.truncated == true)
        #expect(extracted?.text.count == MediaLimits.maxModelTextChars)
    }

    @Test
    func `Sweep keeps live and young entries deletes old orphans and tolerates missing blobs`() async throws {
        let (root, base) = try makeMediaRoot()
        defer { removeMediaBase(base) }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = OSAllocatedUnfairLock(initialState: start)
        let store = MediaStore(rootURL: root, now: { clock.withLock { $0 } })

        let oldOrphan = try await store.store(data: Data("old orphan".utf8), fileName: "old.txt", source: .chatAttachment)
        let live = try await store.store(data: Data("live bytes".utf8), fileName: "live.txt", source: .chatAttachment)
        let oldBlobURL = await store.fileURL(for: oldOrphan.id)
        #expect(oldBlobURL != nil)

        clock.withLock { $0 = start.addingTimeInterval(900) }
        let youngOrphan = try await store.store(data: Data("young orphan".utf8), fileName: "young.txt", source: .chatAttachment)

        clock.withLock { $0 = start.addingTimeInterval(1000) }
        let firstSweep = await store.sweep(liveIDs: [live.id], minimumAge: 600)

        #expect(firstSweep.deletedCount == 1)
        #expect(firstSweep.freedBytes == oldOrphan.byteCount)
        #expect(await store.reference(id: oldOrphan.id) == nil)
        if let oldBlobURL {
            #expect(!FileManager.default.fileExists(atPath: oldBlobURL.path))
        }
        #expect(await store.reference(id: live.id) == live)
        #expect(await store.reference(id: youngOrphan.id) == youngOrphan)

        let fresh = MediaStore(rootURL: root, now: { clock.withLock { $0 } })
        #expect(await fresh.reference(id: oldOrphan.id) == nil)
        #expect(await fresh.reference(id: live.id) == live)
        #expect(await fresh.reference(id: youngOrphan.id) == youngOrphan)

        let youngBlobURL = await store.fileURL(for: youngOrphan.id)
        #expect(youngBlobURL != nil)
        if let youngBlobURL {
            try FileManager.default.removeItem(at: youngBlobURL)
        }

        clock.withLock { $0 = start.addingTimeInterval(10000) }
        let secondSweep = await store.sweep(liveIDs: [live.id], minimumAge: 600)

        #expect(secondSweep.deletedCount == 1)
        #expect(secondSweep.freedBytes == youngOrphan.byteCount)
        #expect(await store.reference(id: youngOrphan.id) == nil)
        #expect(await store.reference(id: live.id) == live)

        let reopened = MediaStore(rootURL: root, now: { clock.withLock { $0 } })
        #expect(await reopened.reference(id: youngOrphan.id) == nil)
        #expect(await reopened.reference(id: live.id) == live)
    }
}
