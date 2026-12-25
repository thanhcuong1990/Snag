import XCTest
@testable import Snag

@MainActor
final class LogsViewModelTests: XCTestCase {

    private var device: SnagDeviceController!
    private var previousProject: SnagProjectController?

    override func setUp() async throws {
        device = SnagDeviceController()
        device.setStreamingLogs(true)
        let project = SnagProjectController()
        project.deviceControllers = [device]
        project.selectedDeviceController = device
        previousProject = SnagController.shared.selectedProjectController
        SnagController.shared.selectedProjectController = project
    }

    override func tearDown() async throws {
        SnagController.shared.selectedProjectController = previousProject
    }

    private func log(_ message: String, tag: String, at second: TimeInterval = 1) {
        let packet = SnagPacket()
        packet.log = SnagLog(timestamp: Date(timeIntervalSince1970: second), level: "info", message: message, tag: tag)
        device.addPacket(newPacket: packet)
    }

    private func wait(_ what: String, until isTrue: () -> Bool) async throws {
        let end = Date().addingTimeInterval(5)
        while !isTrue() {
            guard Date() < end else { return XCTFail("Timed out: \(what)") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Android sends whole seconds.
    func testLogsOfTheSameSecondKeepTheirOrder() {
        log("first", tag: "Checkout")
        log("second", tag: "React Native")
        log("third", tag: "Checkout")
        XCTAssertEqual(device.logs.map(\.message), ["first", "second", "third"])
    }

    func testPausedLogsStillFilterAndClear() async throws {
        log("apple", tag: "Checkout")
        log("pear", tag: "Checkout")
        let model = LogsViewModel()
        model.register()
        try await wait("both logs") { model.items.count == 2 }

        model.isPaused = true
        model.filterTerm = "pear"
        try await wait("the search") { model.items.map(\.message) == ["pear"] }

        // Another app connected and selected its first device.
        NotificationCenter.default.post(name: SnagNotifications.didSelectDevice, object: nil)
        XCTAssertTrue(model.isPaused)

        device.clearLogs()
        try await wait("no logs") { model.items.isEmpty }
    }

    func testANewTagIsListedOnceTheOldestLogsMakeRoom() async throws {
        for index in 0..<1_000 { log("\(index)", tag: "Old") }
        let model = LogsViewModel()
        model.register()
        try await wait("the old tag") { model.tags.contains("Old") }

        log("new", tag: "New", at: 2)
        model.reloadLogs()
        try await wait("the new tag") { model.tags.contains("New") }
    }
}
