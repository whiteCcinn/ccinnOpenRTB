import AVFoundation
import ImageIO
import Testing
@testable import CcinnOpenRTB

/// What is written, read back with AVFoundation.
@Suite("Recording pipeline", .serialized)
struct RecordingPipelineTests {
    private typealias Pixel = RecordingPictures.Pixel

    private static func options(_ change: (inout RecordingOptions) -> Void = { _ in }) -> RecordingOptions {
        var options = RecordingOptions()
        options.sound = false
        change(&options)
        return options
    }

    /// Records `beats` beats of a device that is `color` at each.
    private static func record(_ options: RecordingOptions, beats: Int, in folder: RecordingTestFolder, geometry: DeviceGeometry = RecordingPictures.geometry(),
                               color: (Int) -> Pixel = { _ in .device }, touches: (@Sendable (inout TouchTrack) -> Void)? = nil) async throws -> URL {
        let pipeline = RecordingPipeline(file: try folder.folder.file(named: "test", extension: "mp4"), options: options)
        pipeline.place(geometry, at: 0)
        if let touches { pipeline.touch(touches) }
        let rate = Double(options.boundedFramesPerSecond)
        for index in 0..<beats {
            let time = 100 + Double(index) / rate
            pipeline.captured(RecordingPictures.frame(device: color(index), time: time))
            try await beat(pipeline, at: time)
        }
        return try await pipeline.finish()
    }

    /// One picture more. The encoder may be busy: the beat comes again, as the timer's next one does.
    private static func beat(_ pipeline: RecordingPipeline, at time: Double) async throws {
        let before = pipeline.progress.frames
        for _ in 0..<6_000 {
            await pipeline.step(at: time)
            if pipeline.progress.frames > before { return }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func theMovieHasTheLengthSizeAndPicturesRecorded() async throws {
        let folder = RecordingTestFolder()
        let file = try await Self.record(Self.options(), beats: 30, in: folder)
        let facts = try await MovieFacts(file)
        // (100 + 2·6) × (200 + 2·6) points at 2 pixels a point.
        #expect(facts.size == CGSize(width: 224, height: 424))
        #expect(facts.times.count == 30)
        #expect(abs(facts.duration - 1) < 0.02, "\(facts.duration)")
        #expect(!facts.hasSound)
        let frame = 1.0 / 30
        let isEven = zip(facts.times, facts.times.dropFirst()).allSatisfy { (before: Double, after: Double) -> Bool in
            let gap: Double = after - before
            return abs(gap - frame) < 0.002
        }
        #expect(isEven)
        #expect(folder.files == ["test.mp4"], "no partial file is left: \(folder.files)")
    }

    @Test func sixtyAFrameRate() async throws {
        let folder = RecordingTestFolder()
        let facts = try await MovieFacts(try await Self.record(Self.options { $0.framesPerSecond = 60 }, beats: 30, in: folder))
        #expect(facts.times.count == 30)
        #expect(abs(facts.duration - 0.5) < 0.02, "\(facts.duration)")
    }

    /// The picture's colours are the window's, and the file says what they mean.
    @Test func theColoursAreTheWindows() async throws {
        let folder = RecordingTestFolder()
        let colors = [Pixel(red: 200, green: 40, blue: 90), Pixel(red: 20, green: 160, blue: 220), Pixel(red: 128, green: 128, blue: 128),
                      Pixel(red: 255, green: 255, blue: 255), Pixel(red: 0, green: 0, blue: 0)]
        let file = try await Self.record(Self.options(), beats: 50, in: folder) { colors[$0 / 10] }
        let facts = try await MovieFacts(file)
        #expect(facts.transferFunction == (kCMFormatDescriptionTransferFunction_sRGB as String), "\(facts.transferFunction ?? "none")")
        for (index, color) in colors.enumerated() {
            let image = try await facts.image(at: Double(index * 10 + 8) / 30)
            let inside = RecordingPictures.pixel(image, x: 112, y: 212), around = RecordingPictures.pixel(image, x: 4, y: 4)
            #expect(inside.isNear(color, within: 6), "\(inside) for \(color)")
            #expect(around.isNear(.canvas, within: 6), "\(around)")
        }
    }

    /// A busy Mac misses beats: the movie keeps its time, with fewer pictures.
    @Test func missedBeatsAreLongerPictures() async throws {
        let folder = RecordingTestFolder()
        let pipeline = RecordingPipeline(file: try folder.folder.file(named: "test", extension: "mp4"), options: Self.options())
        pipeline.place(RecordingPictures.geometry(), at: 0)
        for time in [10.0, 10.1, 11.0, 12.0] {
            pipeline.captured(RecordingPictures.frame(device: time == 12 ? Pixel(red: 0, green: 200, blue: 0) : .device, time: time))
            try await Self.beat(pipeline, at: time)
            // The same beat again is no picture.
            await pipeline.step(at: time)
        }
        let facts = try await MovieFacts(try await pipeline.finish())
        #expect(facts.times.count == 4, "one beat, one picture: \(facts.times)")
        #expect(abs(facts.duration - 2) < 0.1, "\(facts.duration)")
        #expect(RecordingPictures.pixel(try await facts.image(at: 1.8), x: 112, y: 212).isNear(.device, within: 8))
    }

    /// Only the newest picture is kept: a thousand of them leave one.
    @Test func lateFramesAreNotQueued() async throws {
        let folder = RecordingTestFolder()
        let pipeline = RecordingPipeline(file: try folder.folder.file(named: "test", extension: "mp4"), options: Self.options())
        pipeline.place(RecordingPictures.geometry(), at: 0)
        let old = RecordingPictures.frame(device: Pixel(red: 0, green: 0, blue: 255), time: 5)
        for _ in 0..<1_000 { pipeline.captured(old) }
        pipeline.captured(RecordingPictures.frame(device: Pixel(red: 0, green: 200, blue: 0), time: 5))
        for index in 0..<10 { try await Self.beat(pipeline, at: 5 + Double(index) / 30) }
        let facts = try await MovieFacts(try await pipeline.finish())
        #expect(facts.times.count == 10)
        #expect(RecordingPictures.pixel(try await facts.image(at: 0), x: 112, y: 212).isNear(Pixel(red: 0, green: 200, blue: 0), within: 8))
    }

    @Test func nothingRecordedLeavesNothing() async throws {
        let folder = RecordingTestFolder()
        let pipeline = RecordingPipeline(file: try folder.folder.file(named: "test", extension: "mp4"), options: Self.options())
        await pipeline.step(at: 1)
        await #expect(throws: RecordingError.noFrames) { try await pipeline.finish() }
        #expect(folder.files.isEmpty)
    }

    @Test func aCancelledRecordingLeavesNothing() async throws {
        let folder = RecordingTestFolder()
        let pipeline = RecordingPipeline(file: try folder.folder.file(named: "test", extension: "mp4"), options: Self.options())
        pipeline.place(RecordingPictures.geometry(), at: 0)
        pipeline.captured(RecordingPictures.frame(time: 1))
        await pipeline.step(at: 1)
        #expect(folder.files == ["test.partial"], "unfinished, under another name: \(folder.files)")
        pipeline.cancel()
        #expect(folder.files.isEmpty, "\(folder.files)")
        await pipeline.step(at: 2)
        #expect(folder.files.isEmpty, "a late beat changes nothing")
    }

    /// Two windows' recordings of the same second are given the same name: nothing is on the disk until the first picture.
    @Test func recordingsOfTheSameSecondAreBothKept() async throws {
        let folder = RecordingTestFolder()
        let wanted = try folder.folder.file(named: "test", extension: "mp4")
        let pipelines = (0..<2).map { _ in RecordingPipeline(file: wanted, options: Self.options()) }
        for pipeline in pipelines {
            pipeline.place(RecordingPictures.geometry(), at: 0)
            pipeline.captured(RecordingPictures.frame(time: 1))
        }
        for index in 0..<10 {
            for (number, pipeline) in pipelines.enumerated() where index < 5 || number == 1 { try await Self.beat(pipeline, at: 1 + Double(index) / 30) }
        }
        #expect(folder.files == ["test 2.partial", "test.partial"], "\(folder.files)")
        let first = try await pipelines[0].finish(), second = try await pipelines[1].finish()
        #expect(folder.files == ["test 2.mp4", "test.mp4"], "\(folder.files)")
        #expect(try await MovieFacts(first).times.count == 5)
        #expect(try await MovieFacts(second).times.count == 10)
    }

    @MainActor
    @Test func theTimerBeatsOnItsOwn() async throws {
        let folder = RecordingTestFolder()
        let pipeline = RecordingPipeline(file: try folder.folder.file(named: "test", extension: "mp4"), options: Self.options())
        pipeline.place(RecordingPictures.geometry(), at: 0)
        pipeline.captured(RecordingPictures.frame(time: RecordingClock.now()))
        pipeline.run()
        #expect(await Wait.until(timeout: .seconds(60)) { pipeline.progress.frames >= 5 })
        let facts = try await MovieFacts(try await pipeline.finish())
        #expect(facts.times.count >= 5)
    }

    // MARK: The picture

    /// White and black replace the canvas, up to the device's edge.
    @Test(arguments: [RecordingOptions.Background.white, .black])
    func theBackgroundIsReplacedUpToTheDevice(background: RecordingOptions.Background) async throws {
        let folder = RecordingTestFolder()
        let file = try await Self.record(Self.options { $0.background = background }, beats: 5, in: folder)
        let image = try await MovieFacts(file).image(at: 0.1)
        let expected = background == .white ? Pixel(red: 255, green: 255, blue: 255) : Pixel(red: 0, green: 0, blue: 0)
        let corner = RecordingPictures.pixel(image, x: 1, y: 1)
        #expect(corner.isNear(expected, within: background == .white ? 12 : 4), "\(corner)")
        // The device's edges: 12 pixels in.
        for (x, y) in [(16, 16), (207, 16), (16, 407), (207, 407), (112, 212)] {
            let pixel = RecordingPictures.pixel(image, x: x, y: y)
            #expect(pixel.isNear(.device, within: 12), "at \(x), \(y): \(pixel)")
        }
        let beside = RecordingPictures.pixel(image, x: 7, y: 212)
        #expect(!beside.isNear(.canvas, within: 20), "no canvas is left: \(beside)")
    }

    @Test func roundedCornersShowTheBackground() throws {
        let geometry = RecordingPictures.geometry(radius: 160)
        var options = Self.options()
        options.background = .white
        let data = try StillCapture.png(of: RecordingPictures.frame(), geometry: geometry, options: options)
        let image = try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(image.width == 224 && image.height == 424)
        let corner = RecordingPictures.pixel(image, x: 15, y: 15)
        #expect(corner.red > 120 && abs(corner.red - corner.green) < 6, "white under a shadow, not the canvas or the device: \(corner)")
        #expect(RecordingPictures.pixel(image, x: 112, y: 212) == .device, "a still is exact")
        let properties = try #require(CGImageSourceCreateWithData(data as CFData, nil)
            .flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] })
        #expect((properties[kCGImagePropertyDPIWidth] as? Double).map { abs($0 - 144) < 1 } == true, "2×: \(properties)")
    }

    /// The canvas behind a turned device is the window's; the picture keeps its size.
    @Test func aDeviceThatTurnsStaysInThePicture() async throws {
        let folder = RecordingTestFolder()
        let pipeline = RecordingPipeline(file: try folder.folder.file(named: "test", extension: "mp4"), options: Self.options())
        pipeline.place(RecordingPictures.geometry(), at: 0)
        pipeline.captured(RecordingPictures.frame(time: 1))
        try await Self.beat(pipeline, at: 1)
        let turned = CGRect(x: 100, y: 100, width: 200, height: 100)
        pipeline.place(RecordingPictures.geometry(device: turned), at: 2)
        pipeline.captured(RecordingPictures.frame(at: turned, time: 3))
        for index in 0..<10 { try await Self.beat(pipeline, at: 3 + Double(index) / 30) }
        let facts = try await MovieFacts(try await pipeline.finish())
        #expect(facts.size == CGSize(width: 224, height: 424))
        let image = try await facts.image(at: 2.2)
        // 424×224 pixels in a 224-pixel-wide picture: scaled to about half, in the middle.
        #expect(RecordingPictures.pixel(image, x: 112, y: 212).isNear(.device, within: 8))
        #expect(RecordingPictures.pixel(image, x: 112, y: 60).isNear(.canvas, within: 8))
        #expect(RecordingPictures.pixel(image, x: 14, y: 212).isNear(.device, within: 8), "its whole width shows")
    }

    /// The content of a window that was resized while it is captured starts elsewhere in the buffer.
    @Test func theContentsPlaceInTheBufferIsHonoured() throws {
        let frame = RecordingPictures.frame(origin: CGPoint(x: 30, y: 50))
        let data = try StillCapture.png(of: frame, geometry: RecordingPictures.geometry(), options: Self.options())
        let image = try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(RecordingPictures.pixel(image, x: 10, y: 10) == .canvas)
        #expect(RecordingPictures.pixel(image, x: 14, y: 14) == .device)
        #expect(RecordingPictures.pixel(image, x: 209, y: 409) == .device)
        #expect(RecordingPictures.pixel(image, x: 214, y: 414) == .canvas)
    }

    @Test(arguments: [true, false])
    func touchesAreDrawnWhereTheyWere(shows: Bool) async throws {
        let folder = RecordingTestFolder()
        let options = Self.options { $0.showsTouches = shows }
        let file = try await Self.record(options, beats: 10, in: folder, geometry: RecordingPictures.geometry(scale: 1),
                                         color: { _ in Pixel(red: 0, green: 0, blue: 0) }, touches: { touches in
                                             touches.press(at: CGPoint(x: 175, y: 100), time: 100)
                                         })
        let image = try await MovieFacts(file).image(at: 0.25)
        // A margin of 24 points: the region starts at (126, 30), where the canvas does.
        let ring = RecordingPictures.pixel(image, x: (175 - 126) * 2, y: (100 - 30) * 2)
        #expect((ring.red > 40) == shows, "\(ring)")
        let elsewhere = RecordingPictures.pixel(image, x: (175 - 126) * 2, y: (200 - 30) * 2)
        #expect(elsewhere.isNear(Pixel(red: 0, green: 0, blue: 0), within: 8), "\(elsewhere)")
    }

    // MARK: Sound

    @Test func theSoundIsInTheMovie() async throws {
        let folder = RecordingTestFolder()
        let pipeline = RecordingPipeline(file: try folder.folder.file(named: "test", extension: "mp4"), options: Self.options { $0.sound = true })
        pipeline.place(RecordingPictures.geometry(), at: 0)
        for index in 0..<30 {
            let time = 50 + Double(index) / 30
            pipeline.captured(RecordingPictures.frame(time: time))
            try await Self.beat(pipeline, at: time)
            if index % 3 == 0, let sound = RecordingPictures.sound(at: time) { pipeline.captured(CapturedSound(buffer: sound)) }
        }
        let file = try await pipeline.finish()
        let facts = try await MovieFacts(file)
        #expect(facts.hasSound)
        #expect(abs(facts.duration - 1) < 0.1, "\(facts.duration)")
    }

    /// A source that never delivers sound does not hold the pictures back.
    @Test func aSilentSourceIsNoProblem() async throws {
        let folder = RecordingTestFolder()
        let file = try await Self.record(Self.options { $0.sound = true }, beats: 120, in: folder)
        let facts = try await MovieFacts(file)
        #expect(facts.times.count == 120)
        #expect(abs(facts.duration - 4) < 0.05, "\(facts.duration)")
    }

    /// Pictures wait for the sound between them: an encoder without room for one may be waiting for a sound that never comes.
    @Test func aSilentTrackIsClosedWhenThereIsNoRoomForPictures() throws {
        let folder = RecordingTestFolder()
        let start = CMTime(seconds: 100, preferredTimescale: 1_000_000)
        func later(_ seconds: Double) -> CMTime { start + CMTime(seconds: seconds, preferredTimescale: 1_000_000) }
        let writer = try MovieWriter(file: try folder.folder.file(named: "test", extension: "mp4"), size: PixelSize(fitting: CGSize(width: 64, height: 64)), framesPerSecond: 30,
                                     sound: true, start: start)
        defer { writer.cancel() }
        var held: [CVPixelBuffer] = []
        while held.count < 100, let buffer = writer.nextBuffer(at: later(1)) { held.append(buffer) }
        #expect(writer.dropped == 1 && writer.frames == 0, "there is no room: \(held.count)")
        #expect(writer.hasOpenSound)
        #expect(writer.nextBuffer(at: later(3)) == nil)
        #expect(!writer.hasOpenSound)
    }

    // MARK: Cutting

    @Test func aCutHasTheKeptPartsLengthAndPictures() async throws {
        let folder = RecordingTestFolder()
        let file = try await Self.record(Self.options(), beats: 60, in: folder) { Pixel(red: $0 < 30 ? 220 : 20, green: 60, blue: 20) }
        let recording = try await Recording.read(file)
        #expect(abs(recording.duration - 2) < 0.03 && recording.width == 224 && recording.bytes > 0)
        let cut = folder.folder.folder.appendingPathComponent("cut.mp4")
        try await MovieTrimmer.trim(recording, to: TrimRange(start: 1.2, end: 1.8), file: cut)
        let facts = try await MovieFacts(cut)
        #expect(abs(facts.duration - 0.6) < 0.08, "\(facts.duration)")
        #expect(facts.size == CGSize(width: 224, height: 424))
        let pixel = RecordingPictures.pixel(try await facts.image(at: 0), x: 112, y: 212)
        #expect(pixel.isNear(Pixel(red: 20, green: 60, blue: 20), within: 12), "it starts at the cut: \(pixel)")
    }

    @Test func trimRangesAreAlwaysInside() {
        #expect(TrimRange.clamped(start: -5, end: 99, total: 10) == TrimRange(start: 0, end: 10))
        #expect(TrimRange.clamped(start: 8, end: 2, total: 10).duration >= TrimRange.shortest - 0.0001)
        #expect(TrimRange.clamped(start: 9.99, end: 10, total: 10).start <= 9.8)
        #expect(TrimRange.clamped(start: .nan, end: .infinity, total: 10) == TrimRange(start: 0, end: 10))
        #expect(TrimRange.clamped(start: 0, end: 5, total: 0.1) == TrimRange(start: 0, end: 0.1))
        #expect(TrimRange.clamped(start: 0, end: 5, total: .nan) == TrimRange(start: 0, end: 0))
        #expect(TrimRange(start: 0, end: 10).isWhole(of: 10) && !TrimRange(start: 0.5, end: 10).isWhole(of: 10))
    }

    // MARK: GIF

    private struct GIF {
        var count: Int
        var delays: [Double]
        var size: (Int, Int)
        let source: CGImageSource

        init(_ file: URL) throws {
            source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
            count = CGImageSourceGetCount(source)
            delays = []
            size = (0, 0)
            for index in 0..<count {
                let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
                let gif = try #require(properties[kCGImagePropertyGIFDictionary] as? [CFString: Any])
                delays.append(try #require(gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double))
                size = (properties[kCGImagePropertyPixelWidth] as? Int ?? 0, properties[kCGImagePropertyPixelHeight] as? Int ?? 0)
            }
        }

        func image(_ index: Int) throws -> CGImage { try #require(CGImageSourceCreateImageAtIndex(source, index, nil)) }
    }

    @Test func aGIFHasTwelvePicturesASecondAndTheRightColours() async throws {
        let folder = RecordingTestFolder()
        // The device changes every 5 of 30 a second: every picture of the GIF is new.
        let file = try await Self.record(Self.options(), beats: 60, in: folder) { (beat: Int) -> Pixel in
            let red = 20 + 4 * (beat % 50), blue = 200 - 3 * beat
            return Pixel(red: red, green: 60, blue: blue)
        }
        let recording = try await Recording.read(file)
        let target = folder.folder.folder.appendingPathComponent("a.gif")
        let plan = try await GIFExporter.export(recording, range: TrimRange(start: 0, end: recording.duration), width: 112, file: target)
        #expect(plan.width == 112 && plan.height == 212)
        let gif = try GIF(target)
        #expect(gif.count == 24, "\(gif.count)")
        #expect(gif.size == (112, 212))
        #expect(gif.delays.allSatisfy { $0 > 0.075 && $0 < 0.095 }, "\(gif.delays)")
        let length: Double = gif.delays.reduce(0, +)
        #expect(abs(length - 2) < 0.02, "\(length)")
        let middle = RecordingPictures.pixel(try gif.image(12), x: 56, y: 106)
        #expect(middle.isNear(Pixel(red: 20 + 4 * 30, green: 60, blue: 200 - 90), within: 18), "\(middle)")
        #expect(RecordingPictures.pixel(try gif.image(20), x: 1, y: 1).isNear(.canvas, within: 14), "what did not change stays")
    }

    @Test func picturesThatAreTheSameAreOnePicture() async throws {
        let folder = RecordingTestFolder()
        let file = try await Self.record(Self.options(), beats: 60, in: folder)
        let recording = try await Recording.read(file)
        let target = folder.folder.folder.appendingPathComponent("a.gif")
        try await GIFExporter.export(recording, range: TrimRange(start: 0, end: 2), file: target)
        let gif = try GIF(target)
        // An encoder may draw a still picture anew at a key frame: a software one does.
        #expect(gif.count <= 6, "\(gif.count) pictures of a still device")
        let length: Double = gif.delays.reduce(0, +)
        #expect(abs(length - 2) < 0.1)
    }

    @Test func aGIFIsBounded() {
        let plan = GIFExporter.Plan(size: CGSize(width: 1_000, height: 2_000), range: TrimRange(start: 3, end: 300))
        #expect(plan.width == 480 && plan.height == 960)
        #expect(plan.times.count == 240 && plan.duration == 20)
        #expect(plan.times.first == 3 && (plan.times.last ?? 0) < 23)
        let small = GIFExporter.Plan(size: CGSize(width: 200, height: 100), range: TrimRange(start: 0, end: 1))
        #expect(small.width == 200, "never larger than the recording")
        #expect(GIFExporter.Plan(size: CGSize(width: 5_000, height: 100), range: TrimRange(start: 0, end: 1), width: 9_999).width == 1_200)
        #expect(GIFExporter.Plan(size: .zero, range: TrimRange(start: 0, end: .nan)).times.count == 1)
    }

    @Test func onlyTheChangedRectangleIsWritten() throws {
        let folder = RecordingTestFolder()
        let file = try folder.folder.file(named: "a", extension: "gif")
        func picture(_ dot: CGRect) throws -> CGImage {
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            for x in stride(from: 0, to: 400, by: 4) {
                context.setFillColor(CGColor(srgbRed: CGFloat(x) / 400, green: CGFloat((x * 37) % 255) / 255, blue: 0.4, alpha: 1))
                context.fill(CGRect(x: x, y: 0, width: 4, height: 400))
            }
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(dot)
            return try #require(context.makeImage())
        }
        let writer = try GIFWriter(file: file, width: 400, height: 400)
        try writer.append(try picture(CGRect(x: 10, y: 10, width: 8, height: 8)), at: 0)
        let first = try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
        #expect(first < 100, "held back until its time is known")
        for index in 1..<10 { try writer.append(try picture(CGRect(x: 10 + index * 3, y: 10, width: 8, height: 8)), at: index * 10) }
        try writer.finish(at: 100)
        let gif = try GIF(file)
        #expect(gif.count == 10 && writer.pictures == 10)
        #expect(gif.delays.allSatisfy { abs($0 - 0.1) < 0.001 }, "\(gif.delays)")
        #expect(RecordingPictures.pixel(try gif.image(9), x: 10 + 27 + 4, y: 400 - 14).isNear(Pixel(red: 255, green: 255, blue: 255), within: 10))
        let total = try #require(try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
        let whole = try folder.folder.file(named: "b", extension: "gif")
        let one = try GIFWriter(file: whole, width: 400, height: 400)
        try one.append(try picture(CGRect(x: 10, y: 10, width: 8, height: 8)), at: 0)
        try one.finish(at: 10)
        let single = try #require(try FileManager.default.attributesOfItem(atPath: whole.path)[.size] as? Int)
        #expect(total < single * 2, "ten pictures take \(total) bytes, one \(single)")
    }

    @Test func aDamagedGIFIsRefused() {
        #expect(GIFPicture(single: Data()) == nil)
        #expect(GIFPicture(single: Data("GIF89a".utf8)) == nil)
        #expect(GIFPicture(single: Data("GIF89a".utf8) + Data([1, 0, 1, 0, 0xF7, 0, 0])) == nil, "a palette that is not there")
        #expect(GIFPicture(single: Data("GIF89a".utf8) + Data([1, 0, 1, 0, 0, 0, 0, 0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0x80, 1, 2])) == nil)
        #expect(GIFPicture(single: Data("GIF89a".utf8) + Data([1, 0, 1, 0, 0, 0, 0, 0x21, 0xF9, 4, 0, 0])) == nil, "blocks without an end")
        #expect(throws: GIFWriter.Failure.self) { try GIFWriter(file: URL(fileURLWithPath: "/nonexistent/a.gif"), width: 10, height: 10) }
        #expect(throws: GIFWriter.Failure.self) { try GIFWriter(file: URL(fileURLWithPath: "/nonexistent/a.gif"), width: 0, height: 10) }
    }
}
