import SwiftUI
import UIKit

final class AgentPagerAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        .landscape
    }
}

@main
struct AgentPagerApp: App {
    @UIApplicationDelegateAdaptor(AgentPagerAppDelegate.self) private var appDelegate
    @State private var viewModel = AgentGridViewModel()

    init() {
        PixelFontRegistry.registerIfNeeded()
    }

    var body: some Scene {
        WindowGroup {
            AgentGridScreen(viewModel: viewModel)
                .onAppear {
                    viewModel.start()
                }
                .onOpenURL { url in
                    viewModel.handleIncomingURL(url)
                }
        }
    }
}
