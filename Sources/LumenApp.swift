import SwiftUI

@main
struct LumenApp: App {
    @StateObject private var pageModel = PageModel()

    init() {
        NotificationPoller.shared.bootstrap()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(pageModel)
                .preferredColorScheme(.dark)
        }
    }
}

final class PageModel: ObservableObject {
    @Published var pageLoaded = false
}

struct ContentView: View {
    @EnvironmentObject var pageModel: PageModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // The page sits inside the safe area so nothing hides under the
            // notch or home indicator; the black behind fills those strips.
            InstagramWebView(pageModel: pageModel)
                .ignoresSafeArea(.keyboard)

            if !pageModel.pageLoaded {
                SplashView()
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.45), value: pageModel.pageLoaded)
        .onAppear {
            // Safety net: never leave the user stuck on the splash screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
                pageModel.pageLoaded = true
            }
        }
        .onChange(of: scenePhase) { newValue in
            if newValue == .active {
                NotificationPoller.shared.pollNow()
            }
        }
    }
}

struct SplashView: View {
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Soft violet glow, matching the app icon motif.
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.49, green: 0.42, blue: 1.0).opacity(0.5),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: 4,
                        endRadius: 170
                    )
                )
                .frame(width: 340, height: 340)
                .blur(radius: 28)

            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 2.5)
                        .frame(width: 92, height: 92)
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.55, green: 0.48, blue: 1.0).opacity(0.75),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 2,
                                endRadius: 34
                            )
                        )
                        .frame(width: 68, height: 68)
                }

                Text("L U M E N")
                    .font(.system(size: 14, weight: .ultraLight))
                    .foregroundColor(Color.white.opacity(0.85))
            }
        }
    }
}
