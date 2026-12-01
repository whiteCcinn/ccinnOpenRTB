import CcinnOpenRTBKit
import SwiftUI

/// Every conversation that is kept: searched, opened, renamed, kept for good, deleted.
struct AssistantHistoryList: View {
    let model: AssistantModel
    let library: AssistantLibrary
    @State private var search = ""
    @State private var renamed: AssistantConversation?
    @State private var newTitle = ""
    @State private var deleted: AssistantConversation?

    var body: some View {
        let found = library.conversations.filter { $0.matches(search) }
        VStack(spacing: 0) {
            searchField
            Divider()
            if found.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(found) { conversation in
                            row(conversation)
                            Divider().padding(.leading, 12)
                        }
                    }
                }
            }
            Divider()
            footer
        }
        .task { await library.loadIfNeeded() }
        .alert("Rename the conversation", isPresented: Binding(get: { renamed != nil }, set: { if !$0 { renamed = nil } }), presenting: renamed) { conversation in
            TextField("Title", text: $newTitle)
            Button("Rename") { model.rename(conversation.id, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete this conversation?", isPresented: Binding(get: { deleted != nil }, set: { if !$0 { deleted = nil } }), presenting: deleted) { conversation in
            Button("Delete", role: .destructive) { model.delete(conversation.id) }
            Button("Cancel", role: .cancel) {}
        } message: { conversation in
            Text("“\(conversation.title)” is removed from this Mac.")
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search questions and answers", text: $search).textFieldStyle(.plain)
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "clock.arrow.circlepath").font(.system(size: 26, weight: .light)).foregroundStyle(.tertiary)
            Text(search.isEmpty ? "No conversations yet" : "Nothing found").font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text("\(library.conversations.count) kept · \(Format.bytes(library.bytes))")
            if !library.unreadable.isEmpty { Text("· \(library.unreadable.count) unreadable").help(library.unreadable.joined(separator: "\n")) }
            Spacer(minLength: 4)
            SettingsLink { Text("Retention…") }.buttonStyle(.link)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func row(_ conversation: AssistantConversation) -> some View {
        HStack(spacing: 4) {
            Button { open(conversation) } label: { AssistantHistoryRow(conversation: conversation) }
                .buttonStyle(.plain)
            Menu { menu(conversation) } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .tint(.secondary)
                .fixedSize()
                .padding(.trailing, 10)
                .accessibilityLabel("Actions for \(conversation.title)")
        }
        .background(model.conversation?.id == conversation.id ? Theme.accent.opacity(0.10) : .clear)
        .contextMenu { menu(conversation) }
    }

    private func open(_ conversation: AssistantConversation) {
        model.open(library.conversation(conversation.id) ?? conversation)
        model.showsHistory = false
    }

    @ViewBuilder private func menu(_ conversation: AssistantConversation) -> some View {
        Button("Rename…") {
            newTitle = conversation.title
            renamed = conversation
        }
        Button("Copy as Markdown") { Pasteboard.copy(conversation.transcript) }
        Button(conversation.isPinned ? "Do Not Keep for Good" : "Keep") { model.setPinned(conversation.id, !conversation.isPinned) }
        Divider()
        Button("Delete…", role: .destructive) { deleted = conversation }
    }
}

private struct AssistantHistoryRow: View {
    let conversation: AssistantConversation

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if conversation.isPinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Theme.accent).accessibilityLabel("Kept") }
                Text(conversation.title).font(.callout).lineLimit(1)
            }
            Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 12)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        let count = conversation.turns.count == 1 ? "1 question" : "\(conversation.turns.count) questions"
        return [conversation.updatedAt.formatted(date: .abbreviated, time: .shortened), count, conversation.subject?.title].compactMap { $0 }.joined(separator: " · ")
    }
}
