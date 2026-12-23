import Foundation

public struct SnagPacket: Sendable {
    public var id: String?
    public var requestInfo: SnagRequestInfo?
    public var project: SnagProject?
    public var device: SnagDevice?
    public var log: SnagLog? = nil
    public var control: SnagControl? = nil
    
    enum CodingKeys: String, CodingKey {
        case id = "packetId"
        case requestInfo
        case project
        case device
        case log
        case control
    }

    /// Roughly the memory this packet holds: its bodies and log text, plus an allowance for the rest.
    var approximateBytes: Int {
        1_024 + (requestInfo?.requestBody?.count ?? 0) + (requestInfo?.responseData?.count ?? 0) + (log?.message.utf8.count ?? 0) + (control?.screenshot?.image?.count ?? 0)
    }
}

extension SnagPacket: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id)
        self.requestInfo = try container.decodeIfPresent(SnagRequestInfo.self, forKey: .requestInfo)
        self.project = try container.decodeIfPresent(SnagProject.self, forKey: .project)
        self.device = try container.decodeIfPresent(SnagDevice.self, forKey: .device)
        self.log = try container.decodeIfPresent(SnagLog.self, forKey: .log)
        self.control = try container.decodeIfPresent(SnagControl.self, forKey: .control)
    }

    public nonisolated func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encodeIfPresent(requestInfo, forKey: .requestInfo)
        try container.encodeIfPresent(project, forKey: .project)
        try container.encodeIfPresent(device, forKey: .device)
        try container.encodeIfPresent(log, forKey: .log)
        try container.encodeIfPresent(control, forKey: .control)
    }
}

