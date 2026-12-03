import SwiftUI

struct InterviewView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var preferences = HikingPreferences()
    @State private var page = 0
    private let titles = ["What brings you outside?", "What matters most?", "Find your pace.", "Make it fit your life."]
    private let experiences = ["New to hiking", "Occasional hiker", "Regular hiker", "Experienced hiker"]
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ProgressView(value: Double(page + 1), total: 4).tint(RhoveTheme.forest)
                    Text("GET TO KNOW YOU · \(page + 1) OF 4").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(titles[page]).font(.largeTitle.bold()).foregroundStyle(RhoveTheme.forest)
                    if page == 0 { motivations }
                    if page == 1 { priorities }
                    if page == 2 { experience }
                    if page == 3 { practical }
                    PrimaryButton(title: page == 3 ? "Find My Trails" : "Continue") {
                        if page < 3 { page += 1 }
                        else {
                            preferences.completed = true
                            if store.editProfile({ $0.preferences = preferences }) { dismiss() }
                        }
                    }
                    if page > 0 { Button("Back") { page -= 1 }.frame(maxWidth: .infinity) }
                }.padding(24)
            }.background(RhoveTheme.cream)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("Skip for Now") { dismiss() } }
                }
                .navigationTitle("Your hiking preferences").navigationBarTitleDisplayMode(.inline)
                .onAppear { preferences = store.profile?.preferences ?? HikingPreferences() }
        }
    }

    private var motivations: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose as many as you like. You can change these later.").foregroundStyle(.secondary)
            ForEach(Motivation.allCases) { item in
                choice(item.rawValue, symbol: item.symbol, selected: preferences.motivations.contains(item.rawValue)) {
                    if preferences.motivations.contains(item.rawValue) {
                        preferences.motivations.removeAll { $0 == item.rawValue }
                        preferences.topPriorities.removeAll { $0 == item.rawValue }
                    } else { preferences.motivations.append(item.rawValue) }
                }
            }
        }
    }

    private var priorities: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Optional: tap up to three motivations in priority order. Tap a ranked choice to remove it.").foregroundStyle(.secondary)
            if preferences.motivations.isEmpty { Text("No motivations selected. Continue without ranking, or go back to choose some.") }
            ForEach(preferences.motivations, id: \.self) { item in
                let rank = preferences.topPriorities.firstIndex(of: item)
                choice(item, symbol: rank.map { "\($0 + 1).circle.fill" } ?? "circle",
                       selected: rank != nil) {
                    if rank != nil { preferences.topPriorities.removeAll { $0 == item } }
                    else if preferences.topPriorities.count < 3 { preferences.topPriorities.append(item) }
                }
            }
            if !preferences.topPriorities.isEmpty { Button("Clear ranking") { preferences.topPriorities = [] } }
        }
    }

    private var experience: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Experience and the difficulty you want today can be different.").foregroundStyle(.secondary)
            ForEach(experiences, id: \.self) { item in
                choice(item, symbol: "figure.hiking", selected: preferences.experience == item) { preferences.experience = item }
            }
            Text("Preferred difficulty").font(.headline)
            Picker("Preferred difficulty", selection: $preferences.difficulty) {
                ForEach(Difficulty.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Text("Comfortable distance").font(.headline)
            Picker("Comfortable distance", selection: $preferences.maxMiles) {
                Text("Up to 3 mi").tag(3.0); Text("Up to 6 mi").tag(6.0)
                Text("Up to 10 mi").tag(10.0); Text("10+ mi").tag(20.0)
            }.pickerStyle(.menu)
        }
    }

    private var practical: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("These preferences help order suggestions. Search filters let you narrow results further.").foregroundStyle(.secondary)
            TextField("Preferred city or park (optional)", text: $preferences.area).textFieldStyle(.roundedBorder)
            Toggle("Prefer dog-friendly trails", isOn: $preferences.dogFriendly)
            Toggle("Prefer accessible trails", isOn: $preferences.accessible)
            Text("Accessibility details in this demo are sample values. Verified access information will be needed before real use.")
                .font(.caption).foregroundStyle(.secondary)
            Label("Change or retake this interview in Profile → Settings.", systemImage: "slider.horizontal.3")
                .font(.subheadline).padding().background(.white, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func choice(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).frame(width: 24)
                Text(title).fontWeight(.medium)
                Spacer()
                if selected { Image(systemName: "checkmark") }
            }.padding(18).foregroundStyle(selected ? Color.white : RhoveTheme.forest)
                .background(selected ? RhoveTheme.forest : .white, in: RoundedRectangle(cornerRadius: 18))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
