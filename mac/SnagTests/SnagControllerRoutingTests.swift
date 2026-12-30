import XCTest
@testable import Snag

@MainActor
final class SnagControllerRoutingTests: XCTestCase {

    private func packet(device deviceId: String, bundle bundleId: String, name: String, url: String) -> SnagPacket {
        let packet = SnagPacket()
        packet.packetId = UUID().uuidString
        packet.requestInfo = SnagRequestInfo(url: url, requestMethod: .get)
        packet.device = SnagDeviceModel()
        packet.device?.deviceId = deviceId
        packet.device?.deviceName = "iPhone 18 Pro"
        packet.project = SnagProjectModel()
        packet.project?.bundleId = bundleId
        packet.project?.projectName = name
        return packet
    }

    private func device(holding packet: SnagPacket) -> (project: SnagProjectController, device: SnagDeviceController)? {
        for project in SnagController.shared.projectControllers {
            for device in project.deviceControllers where device.packets.contains(where: { $0 === packet }) {
                return (project, device)
            }
        }
        return nil
    }

    func testTwoAppsOnOneSimulatorKeepSeparateTraffic() throws {
        let simulator = UUID().uuidString
        let first = "test.routing.first.\(simulator)"
        let second = "test.routing.second.\(simulator)"
        let controller = SnagController.shared

        let a1 = packet(device: simulator, bundle: first, name: "First", url: "https://first/1")
        let b1 = packet(device: simulator, bundle: second, name: "Second", url: "https://second/1")
        let a2 = packet(device: simulator, bundle: first, name: "First", url: "https://first/2")
        controller.addPacket(newPacket: a1)
        controller.addPacket(newPacket: b1)
        controller.addPacket(newPacket: a2)

        let firstApp = try XCTUnwrap(device(holding: a1))
        let secondApp = try XCTUnwrap(device(holding: b1))
        XCTAssertEqual(firstApp.project.bundleId, first)
        XCTAssertEqual(secondApp.project.bundleId, second)
        XCTAssertEqual(secondApp.project.projectName, "Second")
        XCTAssertFalse(firstApp.device === secondApp.device)
        XCTAssertEqual(firstApp.device.packets.map(\.requestInfo?.url), ["https://first/1", "https://first/2"])
        XCTAssertEqual(secondApp.device.packets.map(\.requestInfo?.url), ["https://second/1"])
        XCTAssertEqual(firstApp.device.deviceId, secondApp.device.deviceId)
    }

    private func finished(_ id: String, _ url: String, type: String? = nil) -> SnagPacket {
        let project = SnagProjectModel(), device = SnagDeviceModel()
        return SnagPacket(
            id: id, requestInfo: SnagRequestInfo(url: url, responseHeaders: type.map { ["Content-Type": $0] }),
            project: project, device: device, receivedAt: Date())
    }

    func testAVideoDoesNotPushOutOtherRequests() {
        let device = SnagDeviceController()
        device.addPacket(newPacket: finished("api", "https://a.com/v1/cart"))
        for number in 0...RequestLimit.media {
            device.addPacket(newPacket: finished("v\(number)", "https://a.com/video/\(number).m4s"))
        }
        XCTAssertEqual(device.packets.count, RequestLimit.media + 1)
        XCTAssertEqual(device.packets.prefix(2).map(\.id), ["api", "v1"])
    }

    /// What a request is can become known only with its response.
    func testARequestThatTurnsOutToBeMediaCountsAsMedia() {
        let device = SnagDeviceController()
        device.addPacket(newPacket: finished("first", "https://a.com/photo/1"))
        for number in 1..<RequestLimit.media { device.addPacket(newPacket: finished("v\(number)", "https://a.com/\(number).png")) }
        device.addPacket(newPacket: finished("late", "https://a.com/photo/2"))
        XCTAssertFalse(device.addPacket(newPacket: finished("first", "https://a.com/photo/1", type: "image/png")))
        XCTAssertEqual(device.packets.count, RequestLimit.media + 1)
        device.addPacket(newPacket: finished("late", "https://a.com/photo/2", type: "image/png"))
        XCTAssertEqual(device.packets.count, RequestLimit.media)
        XCTAssertFalse(device.packets.contains { $0.id == "first" })
    }

    func testRestoringKeepsTheNewestOfEachKindInOrder() {
        let device = SnagDeviceController()
        device.addPacket(newPacket: finished("now", "https://a.com/now.png"))
        device.restore([finished("api", "https://a.com/v1/cart")]
            + (0..<RequestLimit.media).map { finished("v\($0)", "https://a.com/\($0).png") } + [finished("now", "https://a.com/now.png")])
        XCTAssertEqual(device.packets.count, RequestLimit.media + 1)
        XCTAssertEqual(device.packets.prefix(2).map(\.id), ["api", "v1"])
        XCTAssertEqual(device.packets.last?.id, "now")
    }

    /// Selecting it again would reload its details with every log or request of another app.
    func testOnlyTheFirstRequestOfTheOpenAppSelectsItself() throws {
        let simulator = UUID().uuidString
        let controller = SnagController.shared
        let before = controller.selectedProjectController
        defer { controller.selectedProjectController = before }
        let first = packet(device: simulator, bundle: "test.select.first.\(simulator)", name: "First", url: "https://first/1")
        controller.addPacket(newPacket: first)
        controller.selectedProjectController = try XCTUnwrap(device(holding: first)).project

        var selections = 0
        let observer = NotificationCenter.default.addObserver(forName: SnagNotifications.didSelectPacket, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { selections += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        controller.receive(packet(device: simulator, bundle: "test.select.second.\(simulator)", name: "Second", url: "https://second/1"))
        XCTAssertEqual(selections, 0)
    }

    func testARequestWithAnyMethodIsDecoded() throws {
        let json = Data(#"{"id":"1","requestInfo":{"url":"https://a.test/","requestMethod":"PROPFIND"}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(SnagPacket.self, from: json).requestInfo?.requestMethod?.rawValue, "PROPFIND")
    }
}
