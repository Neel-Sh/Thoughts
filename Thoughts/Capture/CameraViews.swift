import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

/// Apple's document scanner: finds page edges, straightens them and takes several pages in a row.
struct DocumentScanner: UIViewControllerRepresentable {
    let onFinish: ([CapturedFile]) -> Void
    let onFailure: (Error) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        var parent: DocumentScanner
        init(parent: DocumentScanner) { self.parent = parent }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let pages = (0..<scan.pageCount).compactMap { index -> CapturedFile? in
                guard let data = scan.imageOfPage(at: index).jpegData(compressionQuality: 0.85) else { return nil }
                return CapturedFile(
                    filename: String(localized: "Page \(index + 1)") + ".jpg", typeIdentifier: UTType.jpeg.identifier, data: data
                )
            }
            parent.onFinish(pages)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { parent.dismiss() }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.dismiss()
            parent.onFailure(error)
        }
    }
}

/// The system camera, for a single photo of a whiteboard, a page or a moment.
struct CameraPicker: UIViewControllerRepresentable {
    let onFinish: ([CapturedFile]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var parent: CameraPicker
        init(parent: CameraPicker) { self.parent = parent }

        func imagePickerController(
            _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            let data = (info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.85)
            guard let data else {
                parent.dismiss()
                return
            }
            parent.onFinish([CapturedFile(
                filename: String(localized: "Photo") + ".jpg", typeIdentifier: UTType.jpeg.identifier, data: data
            )])
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

enum CameraSupport {
    static var canScan: Bool { VNDocumentCameraViewController.isSupported }
    static var canTakePhoto: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    /// Asks for the camera if needed. False means access was turned down.
    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }
}
