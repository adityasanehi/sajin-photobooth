import Foundation

/// Optional privileged features, compiled only with -DTROLLSTORE. The core app never depends on this.
enum TrollStoreSupport {
    #if TROLLSTORE
    static let isAvailable = true
    #else
    static let isAvailable = false
    #endif
}
