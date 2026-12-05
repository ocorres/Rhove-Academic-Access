import SwiftUI
import AVFoundation

@MainActor
final class ClipPlayback: ObservableObject {
    @Published var fraction: Double? = nil
    @Published var playing = false
    @Published var unavailable = false
    var player = AVPlayer()
    private var observer: Any?
    private var lastFile: String?

    func configure(_ filename: String?) {
        stopObserving()
        player.pause()
        fraction = nil; playing = false; unavailable = false; lastFile = filename
        guard let filename else { player.replaceCurrentItem(with: nil); return }
        guard let url = Bundle.main.url(forResource: filename, withExtension: "mp4") else {
            unavailable = true; return
        }
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        player.isMuted = true
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.player.currentItem?.status == .failed { self.unavailable = true }
                let duration = self.player.currentItem?.duration.seconds ?? 0
                if duration.isFinite && duration > 0 {
                    self.fraction = max(self.fraction ?? 0, min(1, time.seconds / duration))
                    if time.seconds >= duration - 0.15 { self.playing = false }
                }
            }
        }
        player.play(); playing = true
    }
    func toggle() {
        if playing { pause() }
        else {
            if (fraction ?? 0) >= 0.98 { player.seek(to: .zero) }
            player.play(); playing = true
        }
    }
    func pause() { player.pause(); playing = false }
    func stopObserving() { if let observer { player.removeTimeObserver(observer) }; observer = nil }
    func cleanUp() { pause(); stopObserving() }
}

final class MovieLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var movieLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
struct MovieSurface: UIViewRepresentable {
    var player: AVPlayer
    func makeUIView(context: Context) -> MovieLayerView {
        let view = MovieLayerView(); view.movieLayer.videoGravity = .resizeAspectFill
        view.movieLayer.player = player; return view
    }
    func updateUIView(_ view: MovieLayerView, context: Context) { view.movieLayer.player = player }
}

struct DiscoveryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) var scenePhase
    var active: Bool
    @StateObject private var clip = ClipPlayback()
    @State private var postID: String?
    @State private var visited: Set<String> = []
    @State private var drag: CGFloat = 0
    @State private var detail: Trail?
    @State private var suggested: Trail?
    @State private var showSuggestion = false
    @State private var feedback = ""
    private var post: TrailPost? { store.posts.first { $0.id == postID } }

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Find your next trail.").font(.title2.bold())
                        Text("A little inspiration. Your next adventure.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    RhoveLogo(size: 48)
                }
                if let post, let trail = store.trail(post.trailID) {
                    card(post, trail: trail)
                        .frame(height: max(240, geometry.size.height - 230))
                        .offset(x: drag).rotationEffect(.degrees(Double(drag / 25)))
                        .gesture(DragGesture(minimumDistance: 25)
                            .onChanged { value in
                                if abs(value.translation.width) > abs(value.translation.height) { drag = value.translation.width }
                            }
                            .onEnded { value in
                                if FeedRules.isCompleteSwipe(dx: value.translation.width, dy: value.translation.height,
                                                             screenWidth: geometry.size.width) {
                                    react(like: value.translation.width > 0)
                                }
                                withAnimation(.spring(response: 0.3)) { drag = 0 }
                            })
                    HStack(spacing: 24) {
                        reactionButton("Pass", symbol: "xmark", color: RhoveTheme.clay) { react(like: false) }
                        Button { clip.pause(); detail = trail } label: {
                            Label("Explore Hike", systemImage: "arrow.up.right").font(.subheadline.bold())
                                .padding(.vertical, 15).frame(maxWidth: .infinity)
                                .background(.white, in: Capsule())
                        }.buttonStyle(.plain)
                        reactionButton("Like", symbol: "heart.fill", color: RhoveTheme.forest) { react(like: true) }
                    }
                    HStack {
                        Text(feedback.isEmpty ? "Swipe left to pass · right to like" : feedback).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        undoButton
                        Button("Next") { advance() }.font(.caption.bold()).accessibilityLabel("Next post without reacting")
                    }
                } else {
                    Spacer()
                    ContentUnavailableView("You have seen all trails for now.", systemImage: "leaf", description: Text("Check back later."))
                    undoButton
                    PrimaryButton(title: "Browse Again") { visited = []; advance() }
                    Spacer()
                }
            }.padding(.horizontal, 20).padding(.top, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }.background(RhoveTheme.cream).navigationTitle("Rhove").navigationBarTitleDisplayMode(.inline)
            .onAppear { if postID == nil { advance() } else { clip.configure(post?.video) } }
            .onDisappear { clip.cleanUp() }
            .onChange(of: active) { _, value in if !value { clip.pause() } }
            .onChange(of: scenePhase) { _, phase in if phase != .active { clip.pause() } }
            .sheet(item: $detail) { trail in NavigationStack { TrailDetailView(trail: trail) } }
            .alert("Add \(suggested?.name ?? "this trail") to Interested?", isPresented: $showSuggestion) {
                Button("Add to Interested") { if let suggested { store.addInterested(suggested.id) }; advance() }
                Button("Not Now", role: .cancel) { advance() }
            } message: { Text("You've liked another post about this trail. Save it to learn more when you're ready.") }
    }

    private func card(_ post: TrailPost, trail: Trail) -> some View {
        GeometryReader { size in
            ZStack(alignment: .bottomLeading) {
                BundledPhoto(name: post.image)
                if post.isVideo && !clip.unavailable {
                    MovieSurface(player: clip.player).allowsHitTesting(false)
                }
                LinearGradient(colors: [.black.opacity(0.1), .clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Rhove Field Notes · DEMO").font(.caption2.bold())
                        Spacer()
                        if post.isVideo {
                            Button { clip.toggle() } label: {
                                Image(systemName: clip.playing ? "pause.fill" : "play.fill").padding(10)
                                    .background(.black.opacity(0.3), in: Circle())
                            }.accessibilityLabel(clip.playing ? "Pause video" : "Play video")
                        }
                    }
                    Spacer()
                    if clip.unavailable && post.isVideo { Text("Video unavailable · showing sample photo").font(.caption) }
                    Text(post.title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                    Text(trail.name).font(.headline)
                    Text("\(trail.city) · \(trail.miles.formatted()) mi · \(trail.difficulty.rawValue)").font(.subheadline)
                    Text(post.caption).font(.caption)
                    HStack {
                        Button {
                            store.addInterested(trail.id); feedback = "Added to Interested"
                        } label: {
                            Label(store.isInterested(trail.id) ? "Interested" : "I'm Interested", systemImage: store.isInterested(trail.id) ? "bookmark.fill" : "bookmark")
                                .font(.caption.bold()).padding(10).background(.white.opacity(0.2), in: Capsule())
                        }.disabled(store.isInterested(trail.id))
                        Spacer()
                        Text("Sample scenery").font(.caption2)
                    }
                }.padding(20).foregroundStyle(.white)
                if abs(drag) > 25 {
                    Text(drag > 0 ? "LIKE" : "PASS").font(.largeTitle.weight(.black))
                        .foregroundStyle(drag > 0 ? RhoveTheme.copper : Color.orange)
                        .padding().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 28))
        }
    }
    private func reactionButton(_ title: String, symbol: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title2.bold()).foregroundStyle(color)
                .frame(width: 56, height: 56).background(.white, in: Circle())
        }.accessibilityLabel(title)
    }
    @ViewBuilder private var undoButton: some View {
        if store.lastSwipe != nil {
            Button("Undo") {
                guard let id = store.undoSwipe() else { return }
                visited.remove(id)
                postID = id
                feedback = ""
                clip.configure(post?.video)
            }.font(.caption.bold()).accessibilityIdentifier("feed.undo")
        }
    }
    private func react(like: Bool) {
        guard let post else { return }
        let prompt = store.react(post: post, like: like, fraction: clip.fraction)
        feedback = like ? "Liked · Interested is your choice" : "Passed · preference noted"
        if prompt { clip.pause(); suggested = store.trail(post.trailID); showSuggestion = true }
        else { advance() }
    }
    private func advance() {
        let previousTrail = post?.trailID
        if let postID { visited.insert(postID) }
        let available = store.rankedPosts().filter { !visited.contains($0.id) }
        // Alternate trails when possible so extra exposure doesn't dominate a session.
        let next = available.first { $0.trailID != previousTrail } ?? available.first
        postID = next?.id
        clip.configure(next?.video)
        if !active { clip.pause() }
    }
}
