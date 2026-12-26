import Foundation

// A deliberately tiny test harness. The Command Line Tools toolchain ships
// neither XCTest nor a usable swift-testing host, so `make test` compiles these
// files together with the EdtKit sources into one module and runs them
// directly. Same-module compilation is also what gives the tests access to the
// editor's internals without widening its API.

enum Harness {
    nonisolated(unsafe) static var failures: [String] = []
    nonisolated(unsafe) static var checkCount = 0
    nonisolated(unsafe) static var currentTest = ""
    nonisolated(unsafe) static var testCount = 0
}

func suite(_ name: String, _ body: () -> Void) {
    print("\n\(name)")
    body()
}

func test(_ name: String, _ body: () -> Void) {
    Harness.currentTest = name
    Harness.testCount += 1
    let before = Harness.failures.count
    body()
    let passed = Harness.failures.count == before
    print("  \(passed ? "✓" : "✗") \(name)")
}

func check(_ condition: Bool, _ message: @autoclosure () -> String,
           file: StaticString = #fileID, line: UInt = #line) {
    Harness.checkCount += 1
    guard !condition else { return }
    Harness.failures.append("\(Harness.currentTest): \(message())  [\(file):\(line)]")
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "",
                               file: StaticString = #fileID, line: UInt = #line) {
    let detail = message.isEmpty
        ? "expected \(expected), got \(actual)"
        : "\(message) — expected \(expected), got \(actual)"
    check(actual == expected, detail, file: file, line: line)
}

func expectTrue(_ condition: Bool, _ message: String = "",
                file: StaticString = #fileID, line: UInt = #line) {
    check(condition, message.isEmpty ? "expected true" : message, file: file, line: line)
}

func expectFalse(_ condition: Bool, _ message: String = "",
                 file: StaticString = #fileID, line: UInt = #line) {
    check(!condition, message.isEmpty ? "expected false" : message, file: file, line: line)
}

func expectNotNil<T>(_ value: T?, _ message: String = "",
                     file: StaticString = #fileID, line: UInt = #line) {
    check(value != nil, message.isEmpty ? "expected non-nil" : message, file: file, line: line)
}

/// Deterministic PRNG so a failing fuzz case is reproducible.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func elapsedMilliseconds(_ body: () -> Void) -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    body()
    let end = DispatchTime.now().uptimeNanoseconds
    return Double(end - start) / 1_000_000
}
