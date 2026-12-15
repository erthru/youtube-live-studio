import SwiftUI

struct ContentView: View {
    @StateObject private var session = AppSession()

    var body: some View {
        Group {
            if session.auth.isSignedIn {
                LiveRoomView()
                    .environmentObject(session)
            } else {
                LoginView()
                    .environmentObject(session)
            }
        }
    }
}

#Preview {
    ContentView()
}
