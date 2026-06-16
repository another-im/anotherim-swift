import SwiftUI

struct MainTabScreen: View {
    var body: some View {
        TabView {
            NavigationStack {
                Text("Chats will be restored next.")
                    .navigationTitle("Chats")
            }
            .tabItem {
                Label("Chats", systemImage: "bubble.left.fill")
            }

            NavigationStack {
                Text("Contacts will be restored after chats.")
                    .navigationTitle("Contacts")
            }
            .tabItem {
                Label("Contacts", systemImage: "person.2.fill")
            }

            NavigationStack {
                Text("Settings will be restored later.")
                    .navigationTitle("Settings")
            }
            .tabItem {
                Label("Settings", systemImage: "gearshape.fill")
            }
        }
    }
}
