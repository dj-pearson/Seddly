import SwiftData
import SwiftUI

extension View {
    /// Everything the screens read from the environment. Not limited to debug
    /// builds, because `#Preview` bodies are compiled in release builds too.
    func previewServices() -> some View {
        modifier(PreviewServices())
    }
}

private struct PreviewServices: ViewModifier {
    @State private var services = AppServices.shared
    @State private var calendar = CalendarService()
    @State private var lock = AppLock()

    func body(content: Content) -> some View {
        content
            .appServices(services)
            .environment(calendar)
            .environment(lock)
            .modelContainer(services.container)
    }
}
