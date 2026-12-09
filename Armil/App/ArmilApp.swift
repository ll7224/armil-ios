#if canImport(SwiftUI)
import SwiftUI

@main
public struct ArmilApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var appState = AppState()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            ArmilRootView()
                .environment(appState)
                .environment(\.armilLanguage, appState.language)
                .environment(\.locale, appState.language.locale)
                .onOpenURL { url in
                    appState.handleDeepLink(url)
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        appState.handleSceneBecameActive()
                    case .background:
                        appState.handleSceneMovedToBackground()
                    default:
                        break
                    }
                }
        }
    }
}

public struct ArmilRootView: View {
    @Environment(AppState.self) private var appState

    public init() {}

    public var body: some View {
        Group {
            switch appState.rootRoute {
            case .coldLaunch:
                ColdLaunchView()
            case .pairing(let banner):
                FirstRunPairingView(revocationBanner: banner)
            case .cockpit:
                FocusStackQueueView()
            }
        }
        .tint(ArmilColors.accent)
    }
}
#endif
