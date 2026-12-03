import SwiftUI
import UIKit

@main
struct RhoveApp: App {
    @StateObject private var store = AppStore()
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store).tint(RhoveTheme.forest)
                .preferredColorScheme(.light)
                .alert("Couldn't save your changes", isPresented: Binding(
                    get: { store.storageError != nil },
                    set: { if !$0 { store.storageError = nil } }
                )) {
                    Button("OK") { store.storageError = nil }
                } message: { Text(store.storageError ?? "") }
        }
    }
}

enum RhoveTheme {
    static let forest = Color(red: 28.0 / 255, green: 61.0 / 255, blue: 50.0 / 255) // #1C3D32
    static let cream = Color(red: 246.0 / 255, green: 233.0 / 255, blue: 214.0 / 255) // #F6E9D6
    static let copper = Color(red: 205.0 / 255, green: 136.0 / 255, blue: 81.0 / 255) // #CD8851
    static let pine = Color(red: 20.0 / 255, green: 42.0 / 255, blue: 35.0 / 255) // #142A23
    static let sage = Color(red: 132.0 / 255, green: 155.0 / 255, blue: 135.0 / 255) // #849B87
    // Preserve the separate caution/rejection color rather than using the brand accent.
    static let clay = Color(red: 0.76, green: 0.40, blue: 0.30)
}

struct RhoveLogo: View {
    var size: CGFloat = 44
    var body: some View {
        Image("RhoveMark")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
            .accessibilityHidden(true)
    }
}

struct RhoveWordmark: View {
    var logoSize: CGFloat = 44
    var body: some View {
        HStack(spacing: 8) {
            RhoveLogo(size: logoSize)
            Text("Rhove").font(.title2.bold()).foregroundStyle(RhoveTheme.forest)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rhove")
        .accessibilityIdentifier("brand.wordmark")
    }
}

private enum BundledPhotos {
    // Load loose JPEG resources directly and keep decoded images across view updates.
    static let images: [String: UIImage] = {
        var images: [String: UIImage] = [:]
        for name in ["forest", "ridge", "summit", "woods"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "jpg"),
               let image = UIImage(contentsOfFile: url.path) {
                images[name] = image
            }
        }
        return images
    }()
}

struct BundledPhoto: View {
    let name: String
    var body: some View {
        GeometryReader { geometry in
            if let photo = BundledPhotos.images[name] {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    .accessibilityLabel("Illustrative trail photo")
                    .accessibilityIdentifier("photo.loaded." + name)
            } else {
                ZStack {
                    RhoveTheme.forest
                    Label("Photo unavailable", systemImage: "photo")
                        .foregroundStyle(.white)
                        .accessibilityIdentifier("photo.unavailable." + name)
                }.frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
    }
}

struct PrimaryButton: View {
    let title: String
    var symbol = "arrow.right"
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack { Text(title).fontWeight(.semibold); Spacer(); Image(systemName: symbol) }
                .padding().foregroundStyle(RhoveTheme.pine)
                .background(RhoveTheme.copper, in: RoundedRectangle(cornerRadius: 18))
        }.buttonStyle(.plain)
    }
}

struct Pill: View {
    var text: String
    var body: some View {
        Text(text).font(.caption.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 6)
            .background(RhoveTheme.cream, in: Capsule()).foregroundStyle(RhoveTheme.forest)
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var showInterview = false
    var body: some View {
        Group {
            if store.profile != nil { MainTabs() }
            else { WelcomeView(onRegister: { showInterview = true }) }
        }
        .sheet(isPresented: $showInterview) { InterviewView() }
        // Send queued changes and pick up server updates whenever the app returns to the foreground.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.refreshFromServer() } }
        }
    }
}

struct MainTabs: View {
    @State private var selected = 0
    var body: some View {
        TabView(selection: $selected) {
            NavigationStack { DiscoveryView(active: selected == 0) }
                .tabItem { Label("Discover", systemImage: "sparkles") }.tag(0)
            NavigationStack { SearchView() }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }.tag(1)
            NavigationStack { MyTrailsView() }
                .tabItem { Label("My Trails", systemImage: "bookmark") }.tag(2)
            NavigationStack { ProfileView() }
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }.tag(3)
        }
    }
}
