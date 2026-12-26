import Foundation

DraftStore.shared = DraftStore(directory: FileManager.default.temporaryDirectory
    .appendingPathComponent("edt-tests-shared-\(UUID().uuidString)"))

let wantsBenchmark = CommandLine.arguments.contains("--bench")
let benchmarkOnly = CommandLine.arguments.contains("--bench-only")

if !benchmarkOnly {
    lineIndexTests()
    bidiTests()
    lexerTests()
    invisibleMarkTests()
    selectionFillTests()
    highlighterTests()
    editorTextViewTests()
    menuTests()
    tabBarTests()
    windowResizeBorderTests()
    documentStateTests()
    saveSafetyTests()
    editorCorrectionTests()

    print("\n\(Harness.testCount) tests, \(Harness.checkCount) checks, \(Harness.failures.count) failures")
    for failure in Harness.failures {
        print("  ✗ \(failure)")
    }
}

if wantsBenchmark || benchmarkOnly {
    runBenchmark()
}

exit(Harness.failures.isEmpty ? 0 : 1)
