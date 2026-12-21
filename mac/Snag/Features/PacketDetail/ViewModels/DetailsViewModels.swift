import Foundation
import Combine
import SwiftUI

@MainActor
class DetailViewModelWrapper: ObservableObject {
    @Published var packet: SnagPacket?
    
    private var viewModel: DetailViewModel?
    
    init(viewModel: DetailViewModel?) {
        self.viewModel = viewModel
        self.packet = viewModel?.packet
        
        viewModel?.onChange = { [weak self] in
            self?.packet = self?.viewModel?.packet
        }
    }
}

class OverviewViewModel: BaseViewModel {
    @Published var overviewRepresentation: ContentRepresentation?
    @Published var isLoading: Bool = false
    private var parseTask: Task<Void, Never>?

    deinit { parseTask?.cancel() }

    func register() {
         NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didSelectPacket, object: nil)
         SnagController.shared.packetUpdatedPublisher
             .sink { [weak self] packet in self?.didUpdatePacket(packet) }
             .store(in: &cancellables)
         NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didSelectSavedPacket, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didChangeSecretVisibility, object: nil)
    }

    @objc func didSelectPacket() {
        self.update()
    }

    func didUpdatePacket(_ packet: SnagPacket) {
        if let selectedPacket = SnagController.shared.currentSelectedPacket,
           packet.packetId == selectedPacket.packetId {
            self.update()
        }
    }

    func update() {
        parseTask?.cancel()

        guard let packet = SnagController.shared.currentSelectedPacket,
              let requestInfo = packet.displayInfo else {
            self.overviewRepresentation = nil
            self.isLoading = false
            self.onChange?()
            return
        }
        
        self.isLoading = true
        
        parseTask = Task {
            if Task.isCancelled { return }
            
            // Move expensive generation to detached task
            let overviewText = await Task.detached(priority: .userInitiated) {
                return OverviewRepresentation.generateOverviewText(requestInfo: requestInfo)
            }.value
            
            if !Task.isCancelled {
                await MainActor.run {
                    self.overviewRepresentation = OverviewRepresentation(overviewString: overviewText)
                    self.isLoading = false
                    self.onChange?()
                }
            }
        }
    }
    
    func copyTextToClipboard() { overviewRepresentation?.copyToClipboard() }
}

class CurlViewModel: BaseViewModel {
    @Published var curlRepresentation: ContentRepresentation?
    @Published var isLoading: Bool = false
    @Published var isTruncated: Bool = false
    @Published var forceFullBody: Bool = false
    private var parseTask: Task<Void, Never>?

    deinit { parseTask?.cancel() }

    func register() {
         NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didSelectPacket, object: nil)
         SnagController.shared.packetUpdatedPublisher
             .sink { [weak self] packet in self?.didUpdatePacket(packet) }
             .store(in: &cancellables)
         NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didSelectSavedPacket, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didChangeSecretVisibility, object: nil)
    }

    @objc func didSelectPacket() {
        self.update()
    }

    func didUpdatePacket(_ packet: SnagPacket) {
        if let selectedPacket = SnagController.shared.currentSelectedPacket,
           packet.packetId == selectedPacket.packetId {
            self.update()
        }
    }

    func update() {
        parseTask?.cancel()

        guard let packet = SnagController.shared.currentSelectedPacket,
              let requestInfo = packet.displayInfo else {
            self.curlRepresentation = nil
            self.isLoading = false
            self.isTruncated = false
            self.onChange?()
            return
        }
        
        self.isLoading = true
        
        // Check if it's going to be truncated
        let bodySize = requestInfo.requestBody?.count ?? 0
        self.isTruncated = bodySize > 50 * 1024 && !forceFullBody
        
        parseTask = Task {
            if Task.isCancelled { return }
            
            // Move expensive generation to detached task
            let forceFull = self.forceFullBody
            let curlText = await Task.detached(priority: .userInitiated) {
                return requestInfo.toCurlCommand(pretty: true, limitBody: !forceFull) ?? ""
            }.value
            
            if !Task.isCancelled {
                await MainActor.run {
                    self.curlRepresentation = CURLRepresentation(curlString: curlText)
                    self.isLoading = false
                    self.onChange?()
                }
            }
        }
    }
    
    func toggleFullBody() {
        self.forceFullBody.toggle()
        self.update()
    }
    
    func copyCURLToClipboard() {
        guard let packet = SnagController.shared.currentSelectedPacket,
              let requestInfo = packet.displayInfo else {
            return
        }
        
        // Always copy the full version to clipboard
        let fullCurl = requestInfo.toCurlCommand(pretty: true, limitBody: false) ?? ""
        
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fullCurl, forType: .string)
    }
}

class KeyValueViewModel: BaseViewModel {
    @Published var items: [KeyValue] = []
    @Published var keyValueRepresentation: KeyValueRepresentation?
    /// Captured values of the rows shown masked, by key.
    @Published var hiddenValues: [String: String] = [:]
    @Published var revealedKeys: Set<String> = []
    private var shownPacketId: String?

    func register() {
        NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didSelectPacket, object: nil)
        SnagController.shared.packetUpdatedPublisher
            .sink { [weak self] packet in self?.didUpdatePacket(packet) }
            .store(in: &cancellables)
        NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didSelectSavedPacket, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didChangeSecretVisibility, object: nil)
    }

    @objc func didSelectPacket() {
        self.update()
        self.onChange?()
    }

    func didUpdatePacket(_ packet: SnagPacket) {
        if let selectedPacket = SnagController.shared.currentSelectedPacket,
           packet.packetId == selectedPacket.packetId {
            self.update()
            self.onChange?()
        }
    }

    func update() { }

    /// Shows `rows`, masking values `mask` changes unless secrets are revealed.
    func show(_ rows: [KeyValue], packetId: String?, mask: (String, String) -> String) {
        if packetId != shownPacketId {
            shownPacketId = packetId
            revealedKeys = []
        }
        let revealed = SecretVisibility.shared.isRevealed
        var hidden: [String: String] = [:]
        items = rows.map { row in
            let key = row.key ?? ""
            let value = row.value ?? ""
            let shown = revealed ? value : mask(key, value)
            if shown != value { hidden[key] = value }
            return KeyValue(key: row.key, value: shown)
        }
        hiddenValues = hidden
        keyValueRepresentation = rows.isEmpty ? nil : KeyValueRepresentation(keyValues: items)
    }

    func clear() {
        show([], packetId: nil) { $1 }
    }

    func copyToClipboard() { keyValueRepresentation?.copyToClipboard() }
}

class RequestHeadersViewModel: KeyValueViewModel {
    override func update() {
        guard let packet = SnagController.shared.currentSelectedPacket else { return clear() }
        let rules = SecretVisibility.shared.rules
        show(packet.requestInfo?.requestHeaders?.toKeyValueArray() ?? [], packetId: packet.id) {
            SecretMasking.maskHeader(name: $0, value: $1, rules: rules)
        }
    }
}

class RequestParametersViewModel: KeyValueViewModel {
    override func update() {
        guard let packet = SnagController.shared.currentSelectedPacket,
              let urlString = packet.requestInfo?.url, let url = URL(string: urlString) else { return clear() }
        let rules = SecretVisibility.shared.rules
        show(url.toKeyValueArray(), packetId: packet.id) { key, value in
            rules.isSecret(key) ? SecretMasking.maskValue(value) : value
        }
    }
}

class ResponseHeadersViewModel: KeyValueViewModel {
    override func update() {
        guard let packet = SnagController.shared.currentSelectedPacket else { return clear() }
        let rules = SecretVisibility.shared.rules
        show(packet.requestInfo?.responseHeaders?.toKeyValueArray() ?? [], packetId: packet.id) {
            SecretMasking.maskHeader(name: $0, value: $1, rules: rules)
        }
    }
}

class DataViewModel: BaseViewModel {
    @Published var dataRepresentation: DataRepresentation?
    @Published var isLoading: Bool = false
    private var parseTask: Task<Void, Never>?

    deinit { parseTask?.cancel() }

    func performUpdate(with data: Data?, contentType: String? = nil) {
        // Cancel any existing task
        parseTask?.cancel()
        
        guard let data else {
            self.dataRepresentation = nil
            self.isLoading = false
            return
        }
        
        // Start loading
        self.isLoading = true
        self.dataRepresentation = nil
        
        parseTask = Task {
            // Check if task was cancelled before starting work
            if Task.isCancelled { return }
            
            let result = await ContentRepresentationParser.dataRepresentationAsync(data: data, contentType: contentType)
            
            if !Task.isCancelled {
                await MainActor.run {
                    self.dataRepresentation = result
                    self.isLoading = false
                    self.onChange?()
                }
            }
        }
    }

    func performUpdate(withBase64 base64String: String?, contentType: String? = nil) {
        // Cancel any existing task
        parseTask?.cancel()
        
        guard let base64String, !base64String.isEmpty else {
            self.dataRepresentation = nil
            self.isLoading = false
            return
        }
        
        // Start loading
        self.isLoading = true
        self.dataRepresentation = nil
        
        parseTask = Task {
            // Check if task was cancelled before starting work
            if Task.isCancelled { return }
            
            // Decoding and parsing happens in background
            guard let data = base64String.base64Data else {
                await MainActor.run {
                    self.dataRepresentation = nil
                    self.isLoading = false
                    self.onChange?()
                }
                return
            }
            
            let result = await DataRepresentationParser.parseAsync(data: data)
            
            if !Task.isCancelled {
                await MainActor.run {
                    self.dataRepresentation = result
                    self.isLoading = false
                    self.onChange?()
                }
            }
        }
    }

    func register() {
        NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didSelectPacket, object: nil)
        SnagController.shared.packetUpdatedPublisher
            .sink { [weak self] packet in self?.didUpdatePacket(packet) }
            .store(in: &cancellables)
        NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didSelectSavedPacket, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.didSelectPacket), name: SnagNotifications.didChangeSecretVisibility, object: nil)
    }

    @objc func didSelectPacket() {
        self.update()
        self.onChange?()
    }

    func didUpdatePacket(_ packet: SnagPacket) {
        if let selectedPacket = SnagController.shared.currentSelectedPacket,
           packet.packetId == selectedPacket.packetId {
            self.update()
            self.onChange?()
        }
    }

    func update() { }

    func copyToClipboard() {
        dataRepresentation?.copyToClipboard()
    }
}

class RequestBodyViewModel: DataViewModel {
    override func update() {
        if let packet = SnagController.shared.currentSelectedPacket {
            self.performUpdate(withBase64: packet.displayInfo?.requestBody, contentType: packet.requestInfo?.requestContentType)
        } else {
            self.performUpdate(withBase64: nil)
        }
    }
}

class ResponseDataViewModel: DataViewModel {
    override func update() {
        if let packet = SnagController.shared.currentSelectedPacket {
            self.performUpdate(withBase64: packet.displayInfo?.responseData, contentType: packet.requestInfo?.responseContentType)
        } else {
            self.performUpdate(withBase64: nil)
        }
    }
}
