import Foundation

/// Feilmeldinger i klartekst.
enum ErrorText {
    static func describe(_ error: Error) -> String {
        if let local = error as? LocalizedError, let text = local.errorDescription { return text }
        return String(describing: error)
    }
}
