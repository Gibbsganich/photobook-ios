import SwiftUI
import AVFoundation
import CoreLocation

/// Kamera von iOS
struct CameraView: UIViewControllerRepresentable {
    let OnPicture: (UIImage) -> Void
    @Environment(\.dismiss) private var Dismiss

    static func HasAccess() async -> Bool {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return false }
        return await AVCaptureDevice.requestAccess(for: .video)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let Picker = UIImagePickerController()
        Picker.sourceType = .camera
        Picker.cameraCaptureMode = .photo
        Picker.delegate = context.coordinator
        return Picker
    }

    func updateUIViewController(_ Picker: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let Parent: CameraView
        init(_ Parent: CameraView) { self.Parent = Parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let Picture = info[.originalImage] as? UIImage { Parent.OnPicture(Picture) }
            Parent.Dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { Parent.Dismiss() }
    }

    #if targetEnvironment(simulator)
    /// Der Simulator hat keine Kamera; ein Beispielbild ersetzt die Aufnahme
    static func SamplePicture() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1200)).image { Context in
            UIColor.systemTeal.setFill()
            Context.fill(CGRect(x: 0, y: 0, width: 900, height: 1200))
            UIColor.systemBrown.setFill()
            Context.fill(CGRect(x: 0, y: 800, width: 900, height: 400))
        }
    }
    #endif
}

/// Standort für Aufnahmen mit der Kamera (Ort und Höhe in den Bilddetails). Läuft nur, solange fotografiert wird.
@MainActor
final class LocationFinder: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let Manager = CLLocationManager()
    private var Latest: CLLocation?
    private var StopTask: Task<Void, Never>?

    override init() {
        super.init()
        Manager.delegate = self
        Manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    private var IsAllowed: Bool {
        Manager.authorizationStatus == .authorizedWhenInUse || Manager.authorizationStatus == .authorizedAlways
    }

    /// Fragt beim ersten Mal nach der Erlaubnis und wartet auf die Antwort
    func Start() async {
        StopTask?.cancel()
        if Manager.authorizationStatus == .notDetermined {
            Manager.requestWhenInUseAuthorization()
            for _ in 0..<600 where Manager.authorizationStatus == .notDetermined {
                try? await Task.sleep(for: .seconds(0.2))
            }
        }
        if IsAllowed { Manager.startUpdatingLocation() }
    }

    /// Aktueller Standort; wartet kurz, bis er ausreichend genau ist. Ohne Erlaubnis oder Empfang leer.
    func Current() async -> CLLocation? {
        guard IsAllowed else { return nil }
        for _ in 0..<32 {
            if let Latest, Latest.timestamp.timeIntervalSinceNow > -60, Latest.horizontalAccuracy <= 50 { return Latest }
            try? await Task.sleep(for: .seconds(0.25))
        }
        guard let Latest, Latest.timestamp.timeIntervalSinceNow > -300 else { return nil }
        return Latest
    }

    /// Läuft nach dem Schließen der Kamera kurz weiter, damit die letzte Aufnahme ihren Standort noch erhält
    func StopSoon() {
        StopTask?.cancel()
        StopTask = Task {
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { Stop() }
        }
    }

    func Stop() { Manager.stopUpdatingLocation() }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let Last = locations.last, Last.horizontalAccuracy >= 0 else { return }
        Task { @MainActor in Latest = Last }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
