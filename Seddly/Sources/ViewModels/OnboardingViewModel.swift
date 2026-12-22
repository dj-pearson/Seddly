import Observation

@MainActor
@Observable
final class OnboardingViewModel {
    var currentPage = 0
    private(set) var photoAccess = PhotoLibraryService.access()
    private(set) var isRequestingPermission = false

    let totalPages = 5

    /// iOS lets the user choose between all photos and selected ones.
    func requestPhotoAccess() async {
        isRequestingPermission = true
        photoAccess = await PhotoLibraryService.requestAccess()
        isRequestingPermission = false
    }

    func advancePage() {
        if currentPage < totalPages - 1 { currentPage += 1 }
    }
}
