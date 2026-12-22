import SwiftUI
import AppKit

struct ImageContentView: View {
    let data: Data?
    let image: NSImage?
    
    init(data: Data? = nil, image: NSImage? = nil) {
        self.data = data
        self.image = image
    }
    
    var body: some View {
        let nsImage: NSImage? = {
            if let existing = image { return existing }
            guard let rawData = data, let newImage = NSImage(data: rawData) else { return nil }
            
            // Normalize image size to its pixel dimensions to fix high-DPI blurriness
            if let cgImage = newImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                newImage.size = NSSize(width: cgImage.width, height: cgImage.height)
            }
            return newImage
        }()
        
        if let imageToDisplay = nsImage {
            Image(nsImage: imageToDisplay)
                .resizable()
                .scaledToFit()
                .background(Checkerboard())
                .overlay(Rectangle().strokeBorder(Color.separator, lineWidth: 1))
                .frame(maxWidth: imageToDisplay.size.width, maxHeight: imageToDisplay.size.height)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DetailsTheme.backgroundColor)
        } else {
            EmptyMessage(icon: "photo", title: "Unable to load image".localized)
        }
    }
}

/// Shows which parts of an image are transparent.
private struct Checkerboard: View {
    private static let side: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            var squares = Path()
            for row in 0...Int(size.height / Self.side) {
                for column in stride(from: row % 2, through: Int(size.width / Self.side), by: 2) {
                    squares.addRect(CGRect(
                        x: CGFloat(column) * Self.side, y: CGFloat(row) * Self.side, width: Self.side, height: Self.side))
                }
            }
            context.fill(squares, with: .color(.secondaryLabelColor.opacity(0.15)))
        }
        .accessibilityHidden(true)
    }
}
