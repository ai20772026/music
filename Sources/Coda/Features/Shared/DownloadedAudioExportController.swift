#if os(iOS)
import SwiftUI
import UIKit

@MainActor
final class DownloadedAudioExportController: ObservableObject {
    @Published private(set) var isExporting = false

    private var batch: DownloadExportBatch?
    private var completion: (@MainActor (Int?) -> Void)?
    private var pickerDelegate: PickerDelegate?

    func present(_ batch: DownloadExportBatch, completion: @escaping @MainActor (Int?) -> Void) throws {
        guard !isExporting else { throw CocoaError(.fileReadUnknown) }
        guard let presenter = Self.topViewController() else { throw CocoaError(.fileReadUnknown) }

        let picker = UIDocumentPickerViewController(forExporting: batch.files, asCopy: true)
        let delegate = PickerDelegate { [weak self] count in
            guard let self else { return }
            self.pickerDelegate = nil
            self.finish(exportedCount: count)
        }
        pickerDelegate = delegate
        picker.delegate = delegate
        self.batch = batch
        self.completion = completion
        isExporting = true
        presenter.present(picker, animated: true)
    }

    private func finish(exportedCount: Int?) {
        isExporting = false
        batch = nil
        let completion = completion
        self.completion = nil
        completion?(exportedCount)
    }

    private final class PickerDelegate: NSObject, UIDocumentPickerDelegate {
        let onFinish: @MainActor (Int?) -> Void

        init(onFinish: @escaping @MainActor (Int?) -> Void) { self.onFinish = onFinish }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            MainActor.assumeIsolated { onFinish(urls.count) }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            MainActor.assumeIsolated { onFinish(nil) }
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}
#endif
