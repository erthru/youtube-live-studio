import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var session: AppSession

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 52))
                .foregroundStyle(.red)

            VStack(spacing: 6) {
                Text("YouTube Live Studio")
                    .font(.system(size: 30, weight: .semibold))
                Text("Live-only desktop studio for YouTube. Sign in to open your live room.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            Button {
                Task { await session.auth.signIn(); if session.auth.isSignedIn { await session.onSignedIn() } }
            } label: {
                if session.auth.isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Sign in with Google")
                        .frame(minWidth: 180)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.auth.isBusy)

            if let err = session.auth.lastError ?? session.lastError {
                Text(err)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: 420)
            }

            Text("Local MVP build. OAuth/YouTube API wiring comes next.")
                .font(.caption)
                .foregroundStyle(.tertiary)

            Spacer()
        }
        .padding(40)
        .frame(minWidth: 720, minHeight: 520)
    }
}
