import Foundation
import HarborCore
import Testing

/// Verifies the strict public API surface without `@testable` to guarantee UI compatibility.
final class PublicAPIContractTests {
  @Test func testVerdictRawValuesCaseIterableCodableAndSendable() throws {
    let allCases: [Verdict] = Verdict.allCases
    #expect(allCases == [.identical, .missing, .extra, .changed, .issue])
    #expect(allCases.map(\.rawValue) == ["identical", "missing", "extra", "changed", "issue"])

    func requireSendable<T: Sendable>(_: T) {}
    for verdict in allCases {
      requireSendable(verdict)
      let data = try JSONEncoder().encode(verdict)
      let decoded = try JSONDecoder().decode(Verdict.self, from: data)
      #expect(decoded == verdict)
    }
  }

  @Test func testEntryPublicPropertiesInitOrderCodableAndSendable() throws {
    // Compile-time check for exact parameter labels, order, and types.
    let initializer: (String, Verdict, Int64?, Int64?, String?, String?, String?) -> Entry = Entry
      .init
    let entry = initializer(
      "docs/readme.txt",
      .changed,
      1024,
      2048,
      "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
      "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
      "SHA-256 digest differs."
    )

    let path: String = entry.path
    let verdict: Verdict = entry.verdict
    let sourceSize: Int64? = entry.sourceSize
    let backupSize: Int64? = entry.backupSize
    let sourceHash: String? = entry.sourceHash
    let backupHash: String? = entry.backupHash
    let note: String? = entry.note

    #expect(path == "docs/readme.txt")
    #expect(verdict == .changed)
    #expect(sourceSize == 1024)
    #expect(backupSize == 2048)
    #expect(sourceHash?.count == 64)
    #expect(backupHash?.count == 64)
    #expect(note == "SHA-256 digest differs.")

    func requireSendable<T: Sendable>(_: T) {}
    requireSendable(entry)

    let encoded = try JSONEncoder().encode(entry)
    let decoded = try JSONDecoder().decode(Entry.self, from: encoded)
    #expect(decoded.path == entry.path)
    #expect(decoded.verdict == entry.verdict)
    #expect(decoded.sourceSize == entry.sourceSize)
    #expect(decoded.backupSize == entry.backupSize)
    #expect(decoded.sourceHash == entry.sourceHash)
    #expect(decoded.backupHash == entry.backupHash)
    #expect(decoded.note == entry.note)
  }

  @Test func testVerifierComparePublicSignature() throws {
    // Compile-time verification of exact synchronous static function signature.
    let compareFn: (URL, URL, Bool, @Sendable (Int, Int, String) -> Void) throws -> [Entry] =
      Verifier.compare

    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("TwinHarbor-API-\(UUID().uuidString)", isDirectory: true)
    let src = root.appendingPathComponent("source", isDirectory: true)
    let bak = root.appendingPathComponent("backup", isDirectory: true)
    try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: bak, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    try Data("hello".utf8).write(to: src.appendingPathComponent("a.txt"))
    try Data("hello".utf8).write(to: bak.appendingPathComponent("a.txt"))

    let entries = try compareFn(src, bak, false, { _, _, _ in })
    #expect(entries.count == 1)
    #expect(entries[0].verdict == .identical)
    #expect(entries[0].path == "a.txt")
  }
}
