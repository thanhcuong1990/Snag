import XCTest
@testable import Snag

final class CallSiteTests: XCTestCase {

    private func names(_ caller: String...) -> [String] { CallSite.all(caller).map(\.title) }

    func testReadsSwiftFunctionsAsTheyAreWritten() {
        XCTAssertEqual(names("$s4Shop1AC6secret33_CBFB91A0C4B297BF651A2BB9E3557CA1LLyyF"), ["A.secret"])
        XCTAssertEqual(names("$s4Shop1ACACycfcySi_SStXEfU_"), ["A.init"])
        XCTAssertEqual(names("$s4Shop1AC4makeyyFZ"), ["A.make"])
        XCTAssertEqual(names("$s4Shop3BoxV5fetch_4thenyqd___yx_qd__tXEtSHRd__lF"), ["Box.fetch"])
        XCTAssertEqual(names("$s4Shop3BoxV5valuexvg"), ["Box.value"])
        let added = CallSite.all(["$sSo12NSURLSessionC4ShopE4shopyySiFyycfU_"])
        XCTAssertEqual(added.map(\.name), ["NSURLSession.shop"])
        XCTAssertEqual(added.map(\.module), ["Shop"])
    }

    func testAnAwaitingFunctionAndItsClosuresAreListedOnce() {
        let run = "$s12Snag_Example11ContentViewV14executeRequest33_704D8ADC80041DD2DAEA3996D31946DDLLyy10Foundation10URLRequestVYaF"
        XCTAssertEqual(names(run + "SSs11AnyHashableV_yptXEfU0_", run + "TQ1_", run + "TY2_", "$s1x5ModelC7refreshyyYaFTQ0_"),
                       ["ContentView.executeRequest", "Model.refresh"])
    }

    func testReadsTheStartOfASymbolThatWasCutOff() {
        XCTAssertEqual(names("$s12Snag_Example11ContentViewV4bodyQrvg7SwiftUI0D0PAEE10background_20ignoresSafeAr"), ["ContentView.body"])
        XCTAssertEqual(names("$s12Snag_Exam", "$s", "$s4Shop"), [])
    }

    func testReadsKotlinFunctionsWithTheirLine() {
        let sites = CallSite.all([
            "com.shop.data.CartRepository$load$2.invokeSuspend(CartRepository.kt:57)",
            "com.shop.data.CartRepository.access$fetch(CartRepository.kt:12)",
            "com.shop.ui.CartScreenKt$Cart$1$1.invoke(CartScreen.kt:31)",
            "com.shop.ui.CartViewModel.refresh-IoAF18A(CartViewModel.kt)",
            "com.shop.api.CartService.getCart",
        ])
        XCTAssertEqual(sites.map(\.title), [
            "CartRepository.load (CartRepository.kt:57)", "CartRepository.fetch (CartRepository.kt:12)",
            "CartScreenKt.Cart (CartScreen.kt:31)", "CartViewModel.refresh", "CartService.getCart"])
        XCTAssertEqual(sites.first?.module, "com.shop.data")
    }

    func testLeavesOutWhatIsNotTheApps() {
        XCTAssertEqual(names("main", "__debug_main_executable_dylib_entry_point", "-[RCTHTTPRequestHandler sendRequest:withDelegate:]",
                             "$sIetH_yts5Error_pIegHrzo_TRTQ0_", "-[CartLoader load:]"), ["-[CartLoader load:]"])
    }

    func testTheSenderIsNotTheNetworkingLibrary() {
        let library = "$s9Alamofire7SessionC7performyyF"
        XCTAssertEqual(CallSite.main([library, "$s4Shop1AC4makeyyFZ"])?.name, "A.make")
        XCTAssertEqual(CallSite.main([library])?.name, "Session.perform")
        XCTAssertNil(CallSite.main(nil))
    }
}
