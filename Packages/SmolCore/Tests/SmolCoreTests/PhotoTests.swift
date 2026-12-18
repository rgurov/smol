import Foundation
import ImageIO
import Testing
@testable import SmolCore

@Suite struct PhotoFitUnderLoopTests {
    /// A fake encoder whose size grows with quality and pixel count, and records each call.
    final class FakeEncoder {
        var calls: [(quality: Double, edge: Int)] = []
        let overhead: Int
        init(overhead: Int = 0) { self.overhead = overhead }
        func encode(_ quality: Double, _ edge: Int) -> Data {
            calls.append((quality, edge))
            return Data(count: overhead + Int(1_000_000 * quality * pow(Double(edge) / 4000, 2)))
        }
    }

    @Test func keepsTheStartQualityWhenItFits() throws {
        let fake = FakeEncoder()
        let data = try #require(try fitPhoto(under: 900_000, quality: 0.75, longEdge: 4000, lossy: true, encode: fake.encode))
        #expect(data.count == 750_000)
        #expect(fake.calls.count == 1)
    }

    @Test func bisectsQualityWhenTheFloorFits() throws {
        let fake = FakeEncoder()
        let data = try #require(try fitPhoto(under: 600_000, quality: 0.75, longEdge: 4000, lossy: true, encode: fake.encode))
        #expect(data.count <= 600_000)
        #expect(data.count > 550_000)
        #expect(fake.calls.allSatisfy { $0.edge == 4000 })
    }

    @Test func resizesAtTheFloorQualityWhenQualityIsNotEnough() throws {
        let fake = FakeEncoder()
        let data = try #require(try fitPhoto(under: 100_000, quality: 0.75, longEdge: 4000, lossy: true, encode: fake.encode))
        #expect(data.count <= 100_000)
        #expect(data.count > 80_000)
        #expect(fake.calls.last!.quality == 0.5)
        #expect(fake.calls.last!.edge < 4000)
    }

    @Test func returnsNothingWhenNoSizeFits() throws {
        let fake = FakeEncoder(overhead: 200_000)
        #expect(try fitPhoto(under: 100_000, quality: 0.75, longEdge: 4000, lossy: true, encode: fake.encode) == nil)
    }

    @Test func losslessOutputOnlyResizes() throws {
        let fake = FakeEncoder()
        let data = try #require(try fitPhoto(under: 200_000, quality: 0.75, longEdge: 4000, lossy: false, encode: fake.encode))
        #expect(data.count <= 200_000)
        #expect(fake.calls.allSatisfy { $0.quality == 0.75 })
    }
}

@Suite(.serialized) struct PhotoEncodeTests {
    @Test func everyFormatWritesItsType() async throws {
        let folder = TempFolder()
        let input = folder.file("photo.jpg")
        writeImage(makeImage(width: 400, height: 300), to: input)
        guard case .photo(let source) = try await probe(input) else { Issue.record("not a photo"); return }
        for format in PhotoFormat.allCases {
            let p = plan(source, PhotoOptions(preset: .balanced, format: format))
            let output = outputURL(for: input, fileExtension: p.fileExtension)
            let bytes = try await compressPhoto(source, p, to: output)
            #expect(bytes == fileSize(output))
            let image = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
            #expect(CGImageSourceGetType(image) as String? == p.typeIdentifier)
            #expect(imageProperties(output)[kCGImagePropertyPixelWidth] as? Int == 400)
        }
        #expect(Set(folder.contents) == ["photo.jpg", "photo (smol).jpg", "photo (smol).heic", "photo (smol).png", "photo (smol 2).jpg"])
    }

    @Test func keepsDateOrientationAndFileDates() async throws {
        let folder = TempFolder()
        let input = folder.file("turned.jpg")
        // Stored 1600x1200 with orientation 6 (rotate 90° clockwise): displayed 1200x1600, red quadrant top-right.
        writeImage(makeImage(width: 1600, height: 1200), to: input, orientation: 6)
        let old = Date(timeIntervalSince1970: 1_577_934_245)
        try FileManager.default.setAttributes([.creationDate: old, .modificationDate: old], ofItemAtPath: input.path)
        guard case .photo(let source) = try await probe(input) else { Issue.record("not a photo"); return }
        #expect(source.pixelSize == PixelSize(width: 1200, height: 1600))

        // Same size: ImageIO keeps the stored pixels and the orientation tag.
        let kept = folder.file("kept.jpg")
        _ = try await compressPhoto(source, plan(source, PhotoOptions(preset: .bestQuality, format: .original)), to: kept)
        // Resized: the rotation is baked into the pixels and the tag reset to 1.
        let resized = folder.file("resized.jpg")
        _ = try await compressPhoto(source, plan(source, PhotoOptions(preset: .tiny, format: .jpeg)), to: resized)

        for (output, orientation, width, height) in [(kept, 6, 1600, 1200), (resized, 1, 960, 1280)] {
            let props = imageProperties(output)
            #expect(props[kCGImagePropertyOrientation] as? Int == orientation)
            #expect(props[kCGImagePropertyPixelWidth] as? Int == width)
            #expect(props[kCGImagePropertyPixelHeight] as? Int == height)
            #expect((props[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] as? String == fixtureDate)
            let topRight = displayedColor(output, x: 0.75, y: 0.25), topLeft = displayedColor(output, x: 0.25, y: 0.25)
            #expect(topRight.r > topRight.b + 80, "upright: red quadrant top-right in \(output.lastPathComponent)")
            #expect(topLeft.b > topLeft.r + 80)
            let attributes = try FileManager.default.attributesOfItem(atPath: output.path)
            #expect(attributes[.creationDate] as? Date == old)
            #expect(attributes[.modificationDate] as? Date == old)
        }
    }

    @Test func fitUnderLandsUnderTheTargetOnA12MPPhoto() async throws {
        let folder = TempFolder()
        let input = folder.file("big.jpg")
        writeImage(makeImage(width: 4032, height: 3024), to: input)
        guard case .photo(let source) = try await probe(input) else { Issue.record("not a photo"); return }
        let image = try #require(CGImageSourceCreateWithURL(input as CFURL, nil))
        let atFloor = try #require(encodePhoto(image, type: "public.jpeg", quality: 0.5, maxLongEdge: nil)).count
        let atStart = try #require(encodePhoto(image, type: "public.jpeg", quality: 0.75, maxLongEdge: nil)).count
        // One target the quality search reaches at full size, one that needs a resize.
        for (target, width) in [(Int64(atFloor + atStart) / 2, 4032), (Int64(atFloor / 3), nil)] {
            let output = outputURL(for: input, fileExtension: "jpg")
            let bytes = try await compressPhoto(source, plan(source, PhotoOptions(preset: .fitUnder(bytes: target), format: .jpeg)), to: output)
            #expect(bytes <= target)
            #expect(fileSize(output) == bytes)
            let outWidth = try #require(imageProperties(output)[kCGImagePropertyPixelWidth] as? Int)
            if let width { #expect(outWidth == width) } else { #expect(outWidth < 4032) }
        }
    }

    @Test func estimateIsTheRealTotal() async throws {
        let folder = TempFolder()
        var sources: [PhotoSource] = []
        for (i, size) in [(1600, 1200), (2000, 1500), (900, 1400)].enumerated() {
            let url = folder.file("p\(i).jpg")
            writeImage(makeImage(width: size.0, height: size.1), to: url)
            guard case .photo(let source) = try await probe(url) else { Issue.record("not a photo"); return }
            sources.append(source)
        }
        let options = PhotoOptions(preset: .small, format: .heic)
        var real: Int64 = 0
        for source in sources {
            real += try await compressPhoto(source, plan(source, options), to: outputURL(for: source.url, fileExtension: "heic"))
        }
        #expect(try await estimate(sources, options).bytes == real)
    }

    @Test func neverOverwritesAndLeavesNoTempFile() async throws {
        let folder = TempFolder()
        let input = folder.file("photo.jpg")
        writeImage(makeImage(width: 200, height: 100), to: input)
        guard case .photo(let source) = try await probe(input) else { Issue.record("not a photo"); return }
        let taken = folder.file("taken.jpg")
        try Data("keep me".utf8).write(to: taken)
        await #expect(throws: SmolError.encodingFailed(fileName: "taken.jpg", reason: "A file with that name already exists.")) {
            try await compressPhoto(source, plan(source, PhotoOptions()), to: taken)
        }
        #expect(try Data(contentsOf: taken) == Data("keep me".utf8))
        #expect(Set(folder.contents) == ["photo.jpg", "taken.jpg"])
    }

    @Test func cancelDuringTheLastWriteLeavesNothing() async throws {
        let folder = TempFolder()
        let output = folder.file("out.jpg")
        let task = Task {
            try await writeThenMove(to: output) { temp in
                try Data("done".utf8).write(to: temp)
                withUnsafeCurrentTask { $0?.cancel() }  // as if Cancel arrived during finishWriting
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(folder.contents.isEmpty)
    }

    @Test func longNameStillWrites() async throws {
        let folder = TempFolder()
        let stem = String(repeating: "é", count: 120)  // 240 bytes of UTF-8; with " (smol).jpg" the output name is 251
        let input = folder.file("\(stem).jpg")
        writeImage(makeImage(width: 200, height: 100), to: input)
        guard case .photo(let source) = try await probe(input) else { Issue.record("not a photo"); return }
        let output = outputURL(for: input, fileExtension: "jpg")
        _ = try await compressPhoto(source, plan(source, PhotoOptions(format: .jpeg)), to: output)
        #expect(Set(folder.contents) == [input.lastPathComponent, output.lastPathComponent])
    }

    @Test func skipIfNotSmallerWritesOnlySmallerPhotos() async throws {
        let folder = TempFolder()
        let input = folder.file("photo.jpg")
        writeImage(makeImage(width: 400, height: 300), to: input)
        guard case .photo(let source) = try await probe(input) else { Issue.record("not a photo"); return }
        let png = folder.file("photo (smol).png")  // lossless, so bigger than the JPEG
        let grown = try await compressPhoto(source, plan(source, PhotoOptions(format: .png)), to: png, skipIfNotSmaller: true)
        #expect(grown >= source.fileSize)
        #expect(folder.contents == ["photo.jpg"])
        let jpeg = folder.file("photo (smol).jpg")
        let shrunk = try await compressPhoto(source, plan(source, PhotoOptions(preset: .tiny, format: .jpeg)), to: jpeg, skipIfNotSmaller: true)
        #expect(shrunk < source.fileSize)
        #expect(fileSize(jpeg) == shrunk)
    }

    @Test func missingFolderIsNotWritable() async throws {
        let folder = TempFolder()
        let input = folder.file("photo.jpg")
        writeImage(makeImage(width: 200, height: 100), to: input)
        guard case .photo(let source) = try await probe(input) else { Issue.record("not a photo"); return }
        await #expect(throws: SmolError.destinationNotWritable(folder: "gone")) {
            try await compressPhoto(source, plan(source, PhotoOptions()), to: folder.file("gone/out.jpg"))
        }
    }
}

@Suite struct ProbeTests {
    @Test func rejectsAnimatedAndMultiPageImages() async throws {
        let folder = TempFolder()
        writeFrames(to: folder.file("anim.gif"), type: "com.compuserve.gif")
        writeFrames(to: folder.file("pages.tiff"), type: "public.tiff")
        await #expect(throws: SmolError.animatedImage(fileName: "anim.gif")) { try await probe(folder.file("anim.gif")) }
        await #expect(throws: SmolError.multiPageImage(fileName: "pages.tiff")) { try await probe(folder.file("pages.tiff")) }
    }

    @Test func damagedOrMissingFilesAreUnreadable() async throws {
        let folder = TempFolder()
        try Data("not a jpeg".utf8).write(to: folder.file("broken.jpg"))
        try Data("not a movie".utf8).write(to: folder.file("broken.mov"))
        await #expect(throws: SmolError.unreadable(fileName: "broken.jpg")) { try await probe(folder.file("broken.jpg")) }
        await #expect(throws: SmolError.unreadable(fileName: "broken.mov")) { try await probe(folder.file("broken.mov")) }
        await #expect(throws: SmolError.unreadable(fileName: "missing.jpg")) { try await probe(folder.file("missing.jpg")) }
    }

    @Test func videoValuesThatArentNumbersAreRejectedOrDropped() throws {
        let url = URL(fileURLWithPath: "/tmp/odd.mov")
        func source(duration: Double = 10, natural: CGSize = CGSize(width: 640, height: 480), transform: CGAffineTransform = .identity,
                    frameRate: Float = 30, dataRate: Float = 1e6) throws(SmolError) -> VideoSource {
            try videoSource(url, fileSize: 1, duration: duration, natural: natural, transform: transform, frameRate: frameRate,
                            dataRate: dataRate, audioRate: dataRate, isTenBit: false)
        }
        for duration in [Double.nan, .infinity, 0, 1e300] {
            #expect(throws: SmolError.unreadable(fileName: "odd.mov")) { try source(duration: duration) }
        }
        for transform in [CGAffineTransform(scaleX: .nan, y: 1), CGAffineTransform(scaleX: .infinity, y: 1), CGAffineTransform(scaleX: 1e300, y: 1)] {
            #expect(throws: SmolError.unreadable(fileName: "odd.mov")) { try source(transform: transform) }
        }
        for rate in [Float.nan, .infinity, -1, 1e30] {
            let odd = try source(frameRate: rate, dataRate: rate)
            #expect(odd.frameRate == 30)
            #expect(rate == 1e30 ? (1...1_000_000_000_000).contains(odd.videoBitrate) : odd.videoBitrate == 0)
            #expect(odd.audioBitrate == odd.videoBitrate)
        }
        #expect(try source().pixelSize == PixelSize(width: 640, height: 480))
    }

    @Test func unknownTypesAreUnsupported() async throws {
        let folder = TempFolder()
        try Data("hello".utf8).write(to: folder.file("notes.txt"))
        await #expect(throws: SmolError.unsupportedFormat(fileName: "notes.txt")) { try await probe(folder.file("notes.txt")) }
        #expect(SmolError.unsupportedFormat(fileName: "clip.avi").message.contains("“clip.avi”"))
    }
}
