import SwiftUI
import UniformTypeIdentifiers

/// The app's one Files picker. SwiftUI misbehaves when several `.fileImporter`s are on screen at once (every tab
/// stays alive in a TabView), and the picker can freeze; so every place asks this, and RootTabs shows it.
@Observable @MainActor
final class FilePicker {
    struct Request {
        var types: [UTType]
        var multiple: Bool
        var done: (Result<[URL], Error>) -> Void
    }

    var presented = false
    private(set) var current: Request?

    func pick(_ types: [UTType], multiple: Bool = false, done: @escaping (Result<[URL], Error>) -> Void) {
        current = Request(types: types, multiple: multiple, done: done)
        // Present on the next turn, so the picker opens with these types; and if an earlier request never
        // showed (asked from inside a sheet, say), clear it first instead of staying stuck.
        presented = false
        Task { @MainActor in self.presented = true }
    }

    /// For places that take one item.
    func pickOne(_ types: [UTType], done: @escaping (Result<URL, Error>) -> Void) {
        pick(types) { result in
            switch result {
            case .success(let urls): if let first = urls.first { done(.success(first)) }
            case .failure(let error): done(.failure(error))
            }
        }
    }

    func finish(_ result: Result<[URL], Error>) {
        let request = current
        current = nil
        request?.done(result)
    }
}

extension View {
    /// Shows the shared picker. Attach once, at the root.
    func filePickerHost(_ picker: FilePicker) -> some View {
        @Bindable var picker = picker
        return fileImporter(isPresented: $picker.presented,
                            allowedContentTypes: picker.current?.types ?? [.item],
                            allowsMultipleSelection: picker.current?.multiple ?? false) { picker.finish($0) }
    }
}
