import XCTest
@testable import Snag

@MainActor
final class SidebarTests: XCTestCase {

    private var controller: SnagController { SnagController.shared }
    private var original: (route: MainContentRoute, project: SnagProjectController?)!

    override func setUp() async throws {
        original = (controller.route, controller.selectedProjectController)
    }

    override func tearDown() async throws {
        controller.updateConnections([])
        for project in controller.projectControllers where project.bundleId?.hasPrefix("test.sidebar.") == true {
            project.deviceControllers.forEach { controller.remove($0, from: project) }
        }
        controller.selectedProjectController = original.project
        controller.route = original.route
    }

    private func receive(app: String, device: String, id: String = UUID().uuidString, status: String? = "200") {
        let packet = SnagPacket()
        packet.packetId = id
        packet.requestInfo = SnagRequestInfo(url: "https://example.com/orders", requestMethod: .get,
                                             statusCode: status, startDate: Date(), endDate: status == nil ? nil : Date())
        packet.device = SnagDeviceModel()
        packet.device?.deviceId = device
        packet.device?.deviceName = device
        packet.project = SnagProjectModel()
        packet.project?.bundleId = app
        packet.project?.projectName = app
        controller.receive(packet)
    }

    private func known(_ app: String, _ device: String) throws -> (project: SnagProjectController, device: SnagDeviceController) {
        let key = try XCTUnwrap(SnagClientKey.make(deviceId: device, bundleId: app))
        return try XCTUnwrap(controller.knownDevice(clientKey: key))
    }

    private func ids() -> (app: String, first: String, second: String) {
        let id = UUID().uuidString.lowercased()
        return ("test.sidebar.\(id)", "a-\(id)", "b-\(id)")
    }

    func testDeviceFirstSeenAfterItsConnectionStartsConnected() throws {
        let ids = ids()
        let key = try XCTUnwrap(SnagClientKey.make(deviceId: ids.first, bundleId: ids.app))
        controller.updateConnections([key])
        receive(app: ids.app, device: ids.first)
        let device = try known(ids.app, ids.first).device
        XCTAssertTrue(device.isConnected)

        controller.updateConnections([])
        XCTAssertFalse(device.isConnected)
        XCTAssertNotNil(device.disconnectedAt)

        controller.updateConnections([key])
        XCTAssertNil(device.disconnectedAt)
    }

    func testFailuresCountOnceAndOnlyWhileTheDeviceIsNotOpen() throws {
        let ids = ids()
        receive(app: ids.app, device: ids.first)
        receive(app: ids.app, device: ids.second)
        let (project, first) = try known(ids.app, ids.first)
        let second = try known(ids.app, ids.second).device
        controller.open(first, in: project)
        controller.route = .network

        receive(app: ids.app, device: ids.first, status: "500")
        XCTAssertTrue(first.unseenFailures.isEmpty)

        let id = UUID().uuidString
        receive(app: ids.app, device: ids.second, id: id, status: nil)
        XCTAssertTrue(second.unseenFailures.isEmpty)
        receive(app: ids.app, device: ids.second, id: id, status: "500")
        receive(app: ids.app, device: ids.second, id: id, status: "500")
        XCTAssertEqual(second.unseenFailures, [id])

        controller.open(second, in: project)
        XCTAssertTrue(second.unseenFailures.isEmpty)
    }

    func testRemovingKeepsConnectedDevicesAndMovesTheSelection() throws {
        let ids = ids()
        receive(app: ids.app, device: ids.first)
        receive(app: ids.app, device: ids.second)
        let (project, first) = try known(ids.app, ids.first)
        let second = try known(ids.app, ids.second).device
        controller.open(first, in: project)

        controller.updateConnections([try XCTUnwrap(first.clientKey)])
        controller.remove(first, from: project)
        XCTAssertTrue(project.deviceControllers.contains(first))

        controller.updateConnections([])
        controller.remove(first, from: project)
        XCTAssertTrue(project.selectedDeviceController === second)

        controller.remove(second, from: project)
        XCTAssertFalse(controller.projectControllers.contains(project))
        XCTAssertFalse(controller.selectedProjectController === project)

        receive(app: ids.app, device: ids.first)
        XCTAssertEqual(try known(ids.app, ids.first).device.packets.count, 1)
    }

    func testArrowKeysStopOnceOnAFoldedAppAndSkipFoldedDrafts() throws {
        let ids = ids()
        receive(app: ids.app, device: ids.first)
        receive(app: ids.app, device: ids.second)
        let (project, first) = try known(ids.app, ids.first)
        let second = try known(ids.app, ids.second).device
        project.selectedDeviceController = second
        let draft = RequestDraft(data: RequestDraftData())

        let open = SidebarRows(projects: [project], drafts: [draft], collapsed: [], onlyLocal: false)
        XCTAssertEqual(open.rows.count, 4)
        XCTAssertTrue(try XCTUnwrap(open.row(from: nil, offset: 1)).matches(.device(first, in: project)))
        XCTAssertTrue(try XCTUnwrap(open.row(from: .saved, offset: -1)).matches(.device(second, in: project)))
        XCTAssertNil(open.row(from: .draft(draft), offset: 1))

        let folded = SidebarRows(projects: [project], drafts: [draft],
                                 collapsed: [project.sidebarKey, SidebarRows.draftsKey], onlyLocal: false)
        XCTAssertEqual(folded.rows.count, 2)
        XCTAssertTrue(try XCTUnwrap(folded.row(from: .saved, offset: -1)).matches(.device(second, in: project)))
        XCTAssertNil(folded.row(from: .saved, offset: 1))
    }

    func testCapturedRequestBecomesADraftOnlyOnceEdited() throws {
        let store = RequestDraftStore.shared
        let composer = ComposerController.shared
        let packet = SnagPacket()
        packet.requestInfo = SnagRequestInfo(url: "https://example.com/orders?page=2", requestMethod: .get)

        let untouched = composer.newDraft(from: packet)
        XCTAssertTrue(store.draft(withId: untouched.id) === untouched)
        XCTAssertFalse(store.drafts.contains { $0.id == untouched.id })
        composer.close(untouched.id)
        XCTAssertNil(store.draft(withId: untouched.id))

        let edited = composer.newDraft(from: packet)
        edited.data.method = "POST"
        store.scheduleSave(edited)
        composer.close(edited.id)
        XCTAssertTrue(store.drafts.contains { $0.id == edited.id })
        composer.delete(edited)
        XCTAssertNil(store.draft(withId: edited.id))
    }

    func testDraftTitleLeavesOutTheMethod() {
        var data = RequestDraftData()
        data.url = "https://example.com/v2/orders?page=2"
        XCTAssertEqual(data.title, "/v2/orders")
        data.url = "https://example.com/"
        XCTAssertEqual(data.title, "example.com")
        data.name = "Orders"
        XCTAssertEqual(data.title, "Orders")
    }

    func testIPadRunningIOSGetsTheIPadIcon() {
        let device = SnagDeviceController()
        device.deviceName = "iPad Pro"
        device.deviceDescription = "iOS 27.3"
        XCTAssertEqual(device.iconName, "ipad")
        XCTAssertEqual(device.systemText, "iOS 27.3")
    }
}
