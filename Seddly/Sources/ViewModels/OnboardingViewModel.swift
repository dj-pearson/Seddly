import Observation

@MainActor
@Observable
final class OnboardingViewModel {
    enum Page: Int, CaseIterable {
        case welcome, howItWorks, privacy, photos, notifications
    }

    /// The last two need photo access.
    enum Stage {
        case pages, example, backfill
    }

    var stage = Stage.pages
    private(set) var page = Page.welcome
    private(set) var photoAccess = PhotoLibraryService.access()
    private(set) var isRequestingPermission = false

    var isFirst: Bool { page == .welcome }

    /// iOS lets the user choose between all photos and selected ones.
    func requestPhotoAccess() async {
        isRequestingPermission = true
        photoAccess = await PhotoLibraryService.requestAccess()
        isRequestingPermission = false
    }

    func advance() { page = Page(rawValue: page.rawValue + 1) ?? page }

    func goBack() { page = Page(rawValue: page.rawValue - 1) ?? page }
}
