import ImageIO
import SwiftUI

struct StoryView: View {
    @ObservedObject private var controller = StoryController.shared
    @ObservedObject private var recorder = StoryRecorder.shared
    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if let problem = controller.problem { NoticeBar(kind: .failure, text: problem) }
            if let note = recorder.note { NoticeBar(kind: .info, text: note) }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.packetListAndDetailBackgroundColor)
        .tint(.snagAccent)
    }

    private var isRecording: Bool { recorder.phase == .recording }

    private var toolbar: some View {
        HStack(spacing: 8) {
            ToolbarMenu(title: isRecording ? "\(recorder.app) · \(recorder.deviceName)" : controller.run.title) {
                ForEach(AppRun.sources) { source in
                    Button(source.title) { controller.run = AppRun(device: source.device) }
                }
            }
            .disabled(isRecording)
            .help("The app to record".localized)
            if let story = controller.story {
                Text(isRecording ? story.summary : "\(story.app) on \(story.device): \(story.summary)")
                    .foregroundStyle(Color.secondaryLabelColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if recorder.phase == .finished, controller.story?.scenes.isEmpty == false {
                Button("Save Story…".localized, action: controller.save)
            }
            Button {
                if isRecording { recorder.stop() } else { controller.start() }
            } label: {
                Label(isRecording ? "Stop".localized : "Record".localized, systemImage: isRecording ? "stop.fill" : "record.circle")
            }
            .foregroundStyle(isRecording ? Color.statusRed : Color.labelColor)
            .disabled(!isRecording && controller.run.device == nil)
        }
        .controlSize(.small)
        .font(.snag(.label))
        .toolbarRow()
    }

    @ViewBuilder
    private var content: some View {
        if let story = controller.story, !story.scenes.isEmpty {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(story.scenes) { StorySceneRow(scene: $0).id($0.id) }
                    }
                }
                .onChange(of: story.scenes.count) { _, count in
                    if isRecording { scroll.scrollTo(count, anchor: .bottom) }
                }
            }
        } else if recorder.phase == .finished {
            EmptyMessage(icon: "photo.on.rectangle", title: "No screens were recorded".localized, detail: "Keep the app on screen while you record.".localized)
        } else {
            EmptyMessage(
                icon: "photo.on.rectangle", title: isRecording ? "Use the app".localized : "Record a flow".localized,
                detail: isRecording ? "Each screen appears here, with what the app sends while it is open.".localized
                    : "Press Record and use the app. Snag shows each screen beside the requests and analytics events it sent, ready to share as one page.".localized)
        }
    }
}

private struct StorySceneRow: View {
    let scene: FlowStory.Scene

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                StoryPicture(frame: scene.frame)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text(scene.frame.takenAt.formatted(date: .omitted, time: .standard)).font(.snag(.body, .semibold))
                        if let duration = scene.duration {
                            Text("%.1f s".localized(with: duration)).foregroundStyle(Color.secondaryLabelColor)
                        }
                    }
                    .monospacedDigit()
                    .padding(.bottom, 6)
                    if scene.items.isEmpty {
                        Text("Nothing was sent".localized).foregroundStyle(Color.secondaryLabelColor)
                    }
                    ForEach(scene.items) { StoryItemRow(item: $0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.snag(.label))
            .padding(12)
            Divider()
        }
    }
}

private struct StoryItemRow: View {
    let item: FlowStory.Item
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.kind == .event ? "chart.bar.fill" : "arrow.up.arrow.down")
                .foregroundStyle(item.failed ? Color.statusRed : Color.secondaryLabelColor)
                .frame(width: 16)
                .accessibilityLabel(item.kind == .event ? "Event".localized : "Request".localized)
            Text(item.title).font(.snag(.label).monospaced()).lineLimit(1).truncationMode(.middle).help(item.title)
            Spacer(minLength: 8)
            Text(item.detail).foregroundStyle(item.failed ? Color.statusRed : Color.secondaryLabelColor).monospacedDigit().lineLimit(1)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(isHovered ? Color.secondaryLabelColor.opacity(0.08) : .clear)
        .contentShape(Rectangle())
        .onTapGesture { SnagController.shared.show(requestId: item.requestId) }
        .onHover { isHovered = $0 }
        .help("Show the request in Snag".localized)
        .accessibilityAddTraits(.isButton)
    }
}

/// Decodes a small copy, because hundreds of full pictures would take a lot of memory.
private struct StoryPicture: View {
    let frame: FlowStory.Frame
    @State private var picture: CGImage?

    private static let width: CGFloat = 120

    var body: some View {
        Group {
            if let picture {
                Image(decorative: picture, scale: 2).resizable().aspectRatio(contentMode: .fit)
            } else {
                Color.secondaryLabelColor.opacity(0.1).aspectRatio(0.46, contentMode: .fit)
            }
        }
        .frame(width: Self.width)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondaryLabelColor.opacity(0.25)))
        .accessibilityLabel("Screen".localized)
        .task(id: frame.id) {
            let data = frame.image
            picture = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 660]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
        }
    }
}
