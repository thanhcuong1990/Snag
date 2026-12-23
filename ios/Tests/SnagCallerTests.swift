import XCTest
@testable import Snag

final class SnagCallerTests: XCTestCase {

    func testFindsTheFunctionsThatAwait() async {
        let stack = await outer()
        let symbols = stack.compactMap { address -> String? in
            var info = Dl_info()
            guard let pointer = UnsafeRawPointer(bitPattern: address - 1), dladdr(pointer, &info) != 0 else { return nil }
            return info.dli_sname.map { String(cString: $0) }
        }
        let inner = symbols.firstIndex { $0.contains("5inner") }, outer = symbols.firstIndex { $0.contains("5outer") }
        XCTAssertNotNil(inner, "\(symbols)")
        XCTAssertNotNil(outer, "\(symbols)")
        XCTAssertLessThan(inner ?? 0, outer ?? 0)
    }

    private func outer() async -> [UInt] {
        let stack = await inner()
        return stack
    }

    private func inner() async -> [UInt] {
        await Task.yield()
        return SnagCaller.capture()
    }

    func testNamesOnlyTheAppsCode() {
        var symbols = SnagCaller.Symbols()
        XCTAssertNil(symbols.names(of: [0, 1, 42, UInt(bitPattern: dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc")) + 4]))
        XCTAssertFalse(SnagCaller.Symbols.isAppCode("$s4Snag0A6CallerO7captureSaySuGyFZ"))
        XCTAssertFalse(SnagCaller.Symbols.isAppCode("$ss29withUnsafeTemporaryAllocation"))
        XCTAssertTrue(SnagCaller.Symbols.isAppCode("$s12Snag_Example11ContentViewV4bodyQrvg"))
    }
}
