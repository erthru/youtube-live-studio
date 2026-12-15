import SwiftUI

struct CreateBroadcastSheet: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.dismiss) private var dismiss

    @State private var draft = BroadcastDraft(
        title: "New Live Stream",
        description: "",
        privacy: .private_,
        latency: .normal
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Create New Broadcast")
                .font(.title2.weight(.semibold))

            Form {
                TextField("Title", text: $draft.title)
                TextField("Description", text: $draft.description, axis: .vertical)
                    .lineLimit(3...6)

                Picker("Privacy", selection: $draft.privacy) {
                    ForEach(BroadcastPrivacy.allCases) { p in
                        Text(p.label).tag(p)
                    }
                }

                Picker("Latency", selection: $draft.latency) {
                    ForEach(BroadcastLatency.allCases) { l in
                        Text(l.label).tag(l)
                    }
                }
            }
            .formStyle(.grouped)

            if let err = session.lastError {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    Task { await session.createBroadcast(draft) }
                } label: {
                    if session.phase == .creating {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Create")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.phase == .creating || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
