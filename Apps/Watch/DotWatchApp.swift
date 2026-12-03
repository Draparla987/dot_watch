import SwiftUI
import WidgetKit

@main struct DotWatchApp: App {
    @StateObject private var model = WatchModel()

    init() {
        // Tras instalar una versión nueva, la complicación vuelve a pedir su vista
        // y recoge cambios como el enlace que llama directamente.
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        if UserDefaults.standard.string(forKey: "complicacion-build") != build {
            WidgetCenter.shared.reloadAllTimelines()
            UserDefaults.standard.set(build, forKey: "complicacion-build")
        }
    }

    var body: some Scene {
        WindowGroup { NavigationStack { WatchView(model: model) } }
    }
}
