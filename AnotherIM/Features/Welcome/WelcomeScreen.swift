import SwiftfulRouting
import SwiftUI

struct WelcomeScreen: View {
    @Environment(\.router) private var router

    var body: some View {
        VStack(spacing: 24) {
            Image.logo
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 120, height: 120)

            VStack(spacing: 8) {
                Text("another.im")
                    .font(.largeTitle.bold())
                Text("Local vault is ready. Login and registration wiring comes next.")
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 12) {
                Button("Login") {
                    router.showScreen(.push) { _ in
                        LoginScreen()
                    }
                }
                .buttonStyle(.borderedProminent)

                Button("Register") {
                    router.showScreen(.push) { _ in
                        RegistrationScreen()
                    }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(24)
    }
}
