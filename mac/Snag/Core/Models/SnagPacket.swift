import Cocoa

extension CodingUserInfoKey {
    /// Set on a decoder that only needs to know who sent a packet.
    nonisolated static let skipsRequestInfo = CodingUserInfoKey(rawValue: "skipsRequestInfo")!
}

class SnagPacket: Codable, Identifiable, Equatable, ObservableObject {
    var packetId: String?
    
    let id: String
    
    @Published var requestInfo: SnagRequestInfo?
    
    var project: SnagProjectModel?
    var device: SnagDeviceModel?
    var log: SnagLog?
    var control: SnagControl?
    
    /// The time when this packet was first discovered/received by the Mac app.
    /// Initialized to Date() when the object is created (decoded).
    var discoveryDate: Date = Date()
    
    /// Transient flag to indicate if this packet came from an unauthenticated connection.
    var isUnauthenticated: Bool = false

    /// The video or song this request loads a part of, set when a device receives it. See `MediaStreams`.
    var stream: String?

    var kindCache: (source: SnagRequestInfo, kind: RequestKind)?
    var searchCache: (source: SnagRequestInfo, term: RequestSearchTerm, matches: Bool)?
    var maskedInfoCache: (source: SnagRequestInfo, rules: SecretRules, masked: SnagRequestInfo)?

    enum CodingKeys: String, CodingKey {
        case packetId
        case requestInfo
        case project
        case device
        case log
        case control
    }
    
    init() {
        self.id = UUID().uuidString
        self.discoveryDate = Date()
    }
    
    init(id: String, requestInfo: SnagRequestInfo, project: SnagProjectModel, device: SnagDeviceModel, receivedAt: Date) {
        self.packetId = id
        self.id = id
        self.requestInfo = requestInfo
        self.project = project
        self.device = device
        self.discoveryDate = receivedAt
    }

    required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let pId = try container.decodeIfPresent(String.self, forKey: .packetId)
        self.packetId = pId
        self.id = pId ?? UUID().uuidString
        
        if decoder.userInfo[.skipsRequestInfo] == nil {
            self.requestInfo = try container.decodeIfPresent(SnagRequestInfo.self, forKey: .requestInfo)
        }
        self.project = try container.decodeIfPresent(SnagProjectModel.self, forKey: .project)
        self.device = try container.decodeIfPresent(SnagDeviceModel.self, forKey: .device)
        self.log = try container.decodeIfPresent(SnagLog.self, forKey: .log)
        self.control = try container.decodeIfPresent(SnagControl.self, forKey: .control)
        self.discoveryDate = Date()
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(packetId, forKey: .packetId)
        try container.encode(requestInfo, forKey: .requestInfo)
        try container.encode(project, forKey: .project)
        try container.encode(device, forKey: .device)
        try container.encode(log, forKey: .log)
        try container.encode(control, forKey: .control)
    }
    
    static func == (lhs: SnagPacket, rhs: SnagPacket) -> Bool {
        return lhs.packetId == rhs.packetId &&
               lhs.requestInfo?.statusCode == rhs.requestInfo?.statusCode &&
               lhs.requestInfo?.endDate == rhs.requestInfo?.endDate
    }
}


