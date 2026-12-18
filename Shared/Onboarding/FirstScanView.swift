import SwiftData
import SwiftUI

/// The page or file added during setup, once it has been saved from the review sheet.
struct FirstScanReader<Content: View>: View {
    @Query private var notes: [Note]
    private let content: (Note?) -> Content

    init(since start: Date, @ViewBuilder content: @escaping (Note?) -> Content) {
        _notes = Query(filter: #Predicate<Note> { $0.createdAt > start }, sort: \Note.createdAt, order: .reverse)
        self.content = content
    }

    var body: some View {
        content(notes.first { !($0.attachments ?? []).isEmpty })
    }
}

struct FirstScanCopy: View {
    let since: Date

    var body: some View {
        FirstScanReader(since: since) { note in
            OnboardingText(
                title: note == nil ? Self.title : "Your first page is in.",
                detail: note == nil ? Self.detail : "It's a note now, so you can search it and ask about it."
            )
            .id(note == nil)
            .transition(.opacity)
        }
    }
}

extension FirstScanCopy {
    #if os(macOS)
    static let title: LocalizedStringKey = "Add your first page."
    static let detail: LocalizedStringKey = "Choose a photo or file, or drop one on this window. Thoughts picks out the words, even handwriting."
    #else
    static let title: LocalizedStringKey = "Scan your first image."
    static let detail: LocalizedStringKey = "Or upload a photo or file. Thoughts picks out the words, even handwriting."
    #endif
}

struct FirstScanHero: View {
    let since: Date

    var body: some View {
        FirstScanReader(since: since) { note in
            ZStack {
                if let note {
                    ScannedResult(note: note).transition(.scale(scale: 0.94).combined(with: .opacity))
                } else {
                    SamplePage().transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.45), value: note?.id)
            .sensoryFeedback(.success, trigger: note?.id) { $1 != nil }
        }
    }
}

struct FirstScanActions: View {
    let since: Date
    let onContinue: () -> Void
    @Environment(CaptureCenter.self) private var capture

    var body: some View {
        FirstScanReader(since: since) { note in
            VStack(spacing: 10) {
                if note != nil {
                    Button("Continue", action: onContinue).buttonStyle(InkButtonStyle())
                } else {
                    #if os(macOS)
                    Button("Choose a photo or file", systemImage: "folder") { capture.isPickingFiles = true }.buttonStyle(InkButtonStyle())
                    Text("To scan a page with your iPhone, choose File › Import from iPhone or iPad.")
                        .font(OnboardingType.detail)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                    #else
                    if CameraSupport.canScan {
                        Button("Scan an image", systemImage: "doc.viewfinder", action: capture.scan).buttonStyle(InkButtonStyle())
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { uploads }
                        VStack(spacing: 10) { uploads }
                    }
                    #endif
                    Button("Not now", action: onContinue)
                        .font(OnboardingType.button)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
            }
            .animation(.smooth(duration: 0.3), value: note?.id)
        }
    }

    #if os(iOS)
    @ViewBuilder private var uploads: some View {
        Button { capture.isPickingPhotos = true } label: {
            Label("Upload photo", systemImage: "photo").lineLimit(1).padding(.horizontal, 12)
        }
        .buttonStyle(ClearGlassButtonStyle(isWide: true))
        Button { capture.isPickingFiles = true } label: {
            Label("Upload file", systemImage: "folder").lineLimit(1).padding(.horizontal, 12)
        }
        .buttonStyle(ClearGlassButtonStyle(isWide: true))
    }
    #endif
}

/// What came out of the scan: the page itself, its title and where it was filed.
private struct ScannedResult: View {
    let note: Note

    var body: some View {
        VStack(spacing: 20) {
            if let page = note.sortedAttachments.first {
                FileThumbnail(id: page.id, data: page.data, typeIdentifier: page.typeIdentifier, filename: page.filename)
                    .frame(width: 168, height: 216)
                    .shadow(color: .black.opacity(0.14), radius: 20, y: 12)
            }
            VStack(spacing: 8) {
                Text(note.displayTitle).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    if let theme = note.theme {
                        ThemeDot(theme: theme)
                        Text("Filed under \(Text(theme.title))")
                    } else if note.embeddingKind == nil {
                        WaitingRing().frame(width: 18, height: 18)
                        Text("Reading it")
                    } else {
                        Text("Saved to your notes")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A handwritten recipe being read, line by line, by a bar of glass.
private struct SamplePage: View {
    private static let lines = [
        String(localized: "Grandma's soup"), String(localized: "3 onions, go slow"), String(localized: "Carrots and celery"),
        String(localized: "One whole lemon"), String(localized: "Buy good bread!"),
    ]
    private static let cycle = 5.0
    private let pageSize = CGSize(width: 216, height: 264)

    @State private var start = Date.now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion || scenePhase != .active)) { timeline in
            let moment = timeline.date.timeIntervalSince(start).truncatingRemainder(dividingBy: Self.cycle)
            // Down the page, then a pause with everything read, then fade and begin again.
            let sweep = reduceMotion ? 1 : UnitCurve.easeInOut.value(at: min(max((moment - 0.4) / 2.6, 0), 1))
            let ink = reduceMotion ? 1 : 1 - min(max((moment - 4.5) / 0.5, 0), 1)
            ZStack {
                page(sweep: sweep, ink: ink)
                ScanCorners().stroke(Color.primary, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .frame(width: pageSize.width + 52, height: pageSize.height + 44)
                Capsule()
                    .fill(.clear)
                    .frame(width: pageSize.width + 34, height: 30)
                    .glassEffect(.clear, in: .capsule)
                    .offset(y: (sweep - 0.5) * (pageSize.height - 16))
                    .opacity(reduceMotion ? 0 : min(moment / 0.4, 1) * (1 - min(max((moment - 3) / 0.3, 0), 1)))
            }
        }
        .frame(height: pageSize.height + 60)
        .accessibilityElement()
        .accessibilityLabel("A handwritten recipe being scanned")
    }

    private func page(sweep: Double, ink: Double) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(Array(Self.lines.enumerated()), id: \.offset) { index, line in
                let position = (Double(index) + 0.9) / Double(Self.lines.count + 1)
                let read = min(max((sweep - position) * 9, 0), 1) * ink
                Text(line)
                    .font(.custom("Noteworthy-Bold", fixedSize: index == 0 ? 23 : 17))
                    .foregroundStyle(Color(white: 0.16))
                    .padding(.horizontal, 5)
                    .background(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Color(light: 0xC6E36A, dark: 0xC6E36A).opacity(0.75))
                            .scaleEffect(x: read, anchor: .leading)
                            .opacity(read)
                    }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
        .background(Color(red: 0.995, green: 0.985, blue: 0.955), in: .rect(cornerRadius: 10))
        .shadow(color: .black.opacity(0.16), radius: 22, y: 14)
    }
}

/// Four corner marks, like a viewfinder.
private struct ScanCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let length: CGFloat = 26, radius: CGFloat = 16
        return Path { path in
            for (x, y) in [(rect.minX, rect.minY), (rect.maxX, rect.minY), (rect.maxX, rect.maxY), (rect.minX, rect.maxY)] {
                let inX: CGFloat = x == rect.minX ? 1 : -1, inY: CGFloat = y == rect.minY ? 1 : -1
                path.move(to: CGPoint(x: x, y: y + inY * length))
                path.addLine(to: CGPoint(x: x, y: y + inY * radius))
                path.addQuadCurve(to: CGPoint(x: x + inX * radius, y: y), control: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x + inX * length, y: y))
            }
        }
    }
}
