import SwiftUI

/// TC-F7.
struct MessagesView: View {
    @EnvironmentObject var store: AppStore
    @State private var composing = false
    @State private var opened: Chat?
    private struct Row: Identifiable { var id: UUID; var conversation: Conversation; var person: PublicProfile? }
    struct Chat { var id: UUID; var name: String }

    var body: some View {
        LoadedList(reloadID: "\(store.unread.count)", load: { client, me, token in
            let all = try await client.conversations(me: me, token: token)
            let people = try await client.publicProfiles(all.map { $0.other(than: me) }, token: token)
            return all.map { c in Row(id: c.id, conversation: c, person: people.first { $0.id == c.other(than: me) }) }
        }) { rows, _ in
            if rows.isEmpty { Text("No messages yet. Add a buddy to start a chat.").foregroundStyle(.secondary) }
            ForEach(rows) { row in
                NavigationLink { ChatView(conversation: row.id, name: row.person?.username ?? "Unavailable hiker") } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(row.person?.username ?? "Unavailable hiker").font(.headline)
                            if let date = row.conversation.lastMessageAt {
                                Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        let count = store.unread.filter { $0.conversationId == row.id }.count
                        if count > 0 { Text("\(count)").font(.caption.bold()).padding(7).background(RhoveTheme.copper, in: Circle()) }
                    }
                }
            }
        }
        .navigationTitle("Messages").navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } })) {
            if let opened { ChatView(conversation: opened.id, name: opened.name) }
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("New Message") { composing = true } } }
        .sheet(isPresented: $composing) { NewMessageView { opened = $0 } }
        .onAppear { MessageAlerts.shared.askPermission() }
    }
}

private struct NewMessageView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let choose: (MessagesView.Chat) -> Void
    private struct Option: Identifiable { var id: UUID; var person: PublicProfile }
    var body: some View {
        NavigationStack {
            LoadedList(load: { client, me, token in
                let chats = try await client.conversations(me: me, token: token)
                return try await client.buddies(me: me, token: token).compactMap { person in
                    chats.first { $0.other(than: me) == person.id }.map { Option(id: $0.id, person: person) }
                }
            }) { options, _ in
                if options.isEmpty { Text("Add a buddy first.").foregroundStyle(.secondary) }
                ForEach(options) { option in
                    Button(option.person.username) {
                        choose(.init(id: option.id, name: option.person.username))
                        dismiss()
                    }
                }
            }.navigationTitle("New Message").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } } }
        }
    }
}

struct ChatView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    let conversation: UUID
    let name: String
    @State private var messages: [ChatMessage] = []
    @State private var loaded = false
    @State private var problem: String?
    @State private var text = ""
    @State private var reporting: ReportTarget?

    private var waiting: [UnsentMessage] {
        store.unsent.filter { u in u.conversationID == conversation && !messages.contains { $0.id == u.id } }
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if !loaded && problem == nil { ProgressView() }
                    ForEach(messages) { message in bubble(message).id(message.id) }
                    ForEach(waiting) { message in unsent(message).id(message.id) }
                    if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
                }.padding()
            }
            .onChange(of: messages.last?.id) { _, id in if let id { scroll.scrollTo(id, anchor: .bottom) } }
            .onChange(of: waiting.last?.id) { _, id in if let id { scroll.scrollTo(id, anchor: .bottom) } }
        }
        .background(RhoveTheme.cream)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                if text.unicodeScalars.count >= MessageRules.maxLength { Text("Max 1,000 characters").font(.caption).foregroundStyle(.red) }
                HStack(alignment: .bottom) {
                    TextField("Message", text: $text, axis: .vertical).lineLimit(1...5).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("chat.text")
                        .onChange(of: text) { _, new in text = new.limited(to: MessageRules.maxLength) }
                    Button("Send") { store.queueMessage(text, in: conversation); text = "" }
                        .disabled(!MessageRules.canSend(text)).accessibilityIdentifier("chat.send")
                }
            }.padding().background(.white)
        }
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .sheet(item: $reporting) { ReportView(target: $0) }
        .onAppear { store.openConversation = conversation }
        .onDisappear { if store.openConversation == conversation { store.openConversation = nil } }
        .task {
            // TC-F7-02: new messages appear within five seconds.
            while !Task.isCancelled {
                if scenePhase == .active { await load() }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
        .onChange(of: store.unsent) { _, _ in Task { await load() } }
    }

    private func load() async {
        do {
            let found = try await store.call { client, _, token in try await client.messages(in: conversation, token: token) }
            if messages != found { messages = found }
            loaded = true
            problem = nil
            if store.unread.contains(where: { $0.conversationId == conversation }) || found.last?.senderId != store.session?.userID {
                try await store.call { client, me, token in try await client.markRead(conversation, me: me, token: token) }
            }
        } catch is CancellationError { } catch { problem = store.message(for: error) }
    }

    private func bubble(_ message: ChatMessage) -> some View {
        let mine = message.senderId == store.session?.userID
        return VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
            Text(verbatim: message.body).padding(12)
                .background(mine ? RhoveTheme.sage : .white, in: RoundedRectangle(cornerRadius: 16))
                .contextMenu {
                    if !mine { Button("Report", systemImage: "flag") { reporting = ReportTarget(kind: .message, targetID: message.id.uuidString) } }
                }
            Text(message.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private func unsent(_ message: UnsentMessage) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(verbatim: message.body).padding(12).background(RhoveTheme.sage.opacity(0.5), in: RoundedRectangle(cornerRadius: 16))
            if message.failed {
                if let problem = message.problem { Text(problem).font(.caption2).foregroundStyle(.red) }
                Button("Not sent, tap to retry") { Task { await store.trySending(message.id) } }.font(.caption)
                Button("Delete", role: .destructive) { store.discardUnsent(message.id) }.font(.caption2)
            } else { Text("Sending…").font(.caption2).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .trailing)
    }
}
