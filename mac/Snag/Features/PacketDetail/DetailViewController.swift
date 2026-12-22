import Cocoa
import SwiftUI

enum DetailTab: String {
    case responseBody = "response", responseHeaders = "headers"
    case requestBody = "request", requestHeaders, query, curl
    case overview
}

class DetailViewController: BaseViewController {

    var viewModel: DetailViewModel?
    
    private var hostingView: NSHostingView<DetailsView>?
    
    override func setup() {
        
        guard let viewModel = self.viewModel else { return }
        
        let detailsView = DetailsView(viewModelWrapper: DetailViewModelWrapper(viewModel: viewModel))
        
        let hostingView = NSHostingView(rootView: detailsView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(hostingView)
        
        NSLayoutConstraint.activate([
            hostingView.topAnchor.constraint(equalTo: self.view.topAnchor),
            hostingView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            hostingView.bottomAnchor.constraint(equalTo: self.view.bottomAnchor)
        ])
        
        self.hostingView = hostingView
    }
}

