import Foundation
import Testing
@testable import CcinnOpenRTBKit

@Suite("Input files")
struct InputFileTests {
    private final class Folder {
        let url: URL

        init() throws {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("ccinn-input-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: url) }

        func file(_ name: String, _ data: Data) throws -> URL {
            let file = url.appendingPathComponent(name)
            try data.write(to: file)
            return file
        }
    }

    private func failure(_ url: URL) -> InputFile.Failure? {
        do {
            _ = try InputFile.read(url)
            return nil
        } catch {
            return error
        }
    }

    @Test(arguments: ["a.json", "a.XML", "a.vast", "a.html", "a.htm", "a.txt", "a.log"])
    func textFilesOfTheKindsTheSimulatorReads(_ name: String) throws {
        let folder = try Folder()
        #expect(try InputFile.read(folder.file(name, Data("{\"é\":1}\n".utf8))) == "{\"é\":1}\n")
    }

    @Test func encodings() throws {
        let folder = try Folder()
        #expect(try InputFile.read(folder.file("bom.json", Data([0xEF, 0xBB, 0xBF]) + Data("{}".utf8))) == "{}")
        let utf16 = try #require("<VAST/>".data(using: .utf16))
        #expect(try InputFile.read(folder.file("utf16.xml", utf16)) == "<VAST/>")
        // Not UTF-8: read as Latin-1 rather than refused.
        #expect(try InputFile.read(folder.file("latin.txt", Data([0x63, 0x61, 0x66, 0xE9]))) == "café")
        #expect(try InputFile.read(folder.file("declared.xml", Data("<?xml version=\"1.0\" encoding=\"ISO-8859-1\"?><a>".utf8) + Data([0xE9]))).hasSuffix("é"))
    }

    @Test func whatIsRefusedSaysWhy() throws {
        let folder = try Folder()
        #expect(failure(try folder.file("a.png", Data("x".utf8))) == .unsupported(name: "a.png"))
        #expect(failure(try folder.file("noextension", Data("x".utf8))) == .unsupported(name: "noextension"))
        #expect(failure(try folder.file("empty.json", Data())) == .empty(name: "empty.json"))
        #expect(failure(try folder.file("binary.txt", Data([0x50, 0x00, 0x51]))) == .notText(name: "binary.txt"))
        #expect(failure(folder.url.appendingPathComponent("missing.json")) == .notAFile(name: "missing.json"))
        let directory = folder.url.appendingPathComponent("folder.json", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #expect(failure(directory) == .notAFile(name: "folder.json"))
        let remote = try #require(URL(string: "https://ads.example/a.json"))
        #expect(failure(remote) == .notAFile(name: "a.json"))
        for failure in [InputFile.Failure.tooLarge(name: "a.log", bytes: 12 << 20), .notText(name: "a"), .unreadable(name: "a", reason: "no")] {
            #expect(failure.localizedDescription.contains("“a"))
        }
        #expect(InputFile.Failure.tooLarge(name: "a.log", bytes: 12 << 20).localizedDescription.contains("12.0 MB"))
    }

    @Test func theLimitIsTenMegabytes() throws {
        #expect(InputFile.maximumBytes == 10 * 1024 * 1024)
        let folder = try Folder()
        let atLimit = try folder.file("limit.txt", Data(repeating: 0x20, count: InputFile.maximumBytes))
        #expect(try InputFile.read(atLimit).utf8.count == InputFile.maximumBytes)
        let over = try folder.file("over.txt", Data(repeating: 0x20, count: InputFile.maximumBytes + 1))
        #expect(failure(over) == .tooLarge(name: "over.txt", bytes: InputFile.maximumBytes + 1))
    }

    /// A pipe never ends and a link may lead to one: only regular files are read.
    @Test func pipesAndDevicesAreNotRead() throws {
        let folder = try Folder()
        let pipe = folder.url.appendingPathComponent("pipe.txt")
        #expect(mkfifo(pipe.path, 0o600) == 0)
        #expect(failure(pipe) == .notAFile(name: "pipe.txt"))
        let link = folder.url.appendingPathComponent("zero.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/dev/zero"))
        #expect(failure(link) == .notAFile(name: "zero.txt"))
        let target = try folder.file("target.json", Data("{}".utf8))
        let good = folder.url.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: good, withDestinationURL: target)
        #expect(try InputFile.read(good) == "{}")
    }
}
