#if !canImport(Darwin)
import Foundation

/// Foundation on Linux has no string catalogs. The core tests run there, and
/// see the English source text.
extension String {
    init(localized text: String) { self = text }
}
#endif
