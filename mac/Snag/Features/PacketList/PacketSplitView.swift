import SwiftUI

struct PacketSplitView: View {
    @AppStorage(SnagConstants.packetsSplitRatioKey) private var belowRatio: Double = 0.5
    @AppStorage(SnagConstants.detailsBesideSplitRatioKey) private var besideRatio: Double = 0.5
    @ObservedObject private var position = DetailsPosition.shared
    @State private var isDragging = false
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geometry in
            let isBeside = position.isBeside
            let length = isBeside ? geometry.size.width : geometry.size.height
            let layout = isBeside ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            // The same views in either layout, so switching keeps the filters and the selection.
            layout {
                PacketsViewControllerWrapper()
                    .frame(width: isBeside ? listLength(besideRatio, of: length, minimum: 380) : nil,
                           height: isBeside ? nil : listLength(belowRatio, of: length, minimum: 140))
                ResizableDivider(isDragging: $isDragging, orientation: isBeside ? .horizontal : .vertical)
                    .gesture(drag(isBeside: isBeside, length: length))
                DetailViewControllerWrapper()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .onChange(of: geometry.size.width >= DetailsPosition.minimumWidth, initial: true) { _, hasRoom in
                position.hasRoom = hasRoom
            }
        }
    }

    private func listLength(_ ratio: Double, of length: CGFloat, minimum: CGFloat) -> CGFloat {
        min(max(length * ratio, minimum), max(length - minimum, minimum))
    }

    private func drag(isBeside: Bool, length: CGFloat) -> some Gesture {
        DragGesture(coordinateSpace: .global)
            .onChanged { value in
                let start = dragStart ?? (isBeside ? besideRatio : belowRatio)
                dragStart = start
                isDragging = true
                let moved = isBeside ? value.translation.width : value.translation.height
                let ratio = min(max(start + moved / length, 0.1), 0.9)
                if isBeside { besideRatio = ratio } else { belowRatio = ratio }
            }
            .onEnded { _ in
                dragStart = nil
                isDragging = false
            }
    }
}
