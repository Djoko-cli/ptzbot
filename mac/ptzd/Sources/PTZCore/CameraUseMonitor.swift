import Foundation

/// Ce que macOS dit de l'usage de la caméra : une app l'a ouverte (go2rtc et son ffmpeg, FaceTime, un navigateur…), lu par
/// `kCMIODevicePropertyDeviceIsRunningSomewhere`. Lisible sans accès caméra : mesuré le 07/12 depuis un processus sans
/// autorisation, 0 puis 1 puis 0 autour d'une capture (spec caméra coincée § 2). Tant que go2rtc précharge le flux, la
/// caméra est ouverte en continu : ce signal dit alors « en usage » sans distinguer go2rtc d'un appel.
@MainActor
public protocol CameraUseMonitor: AnyObject {
    /// true : une app se sert de la caméra ; false : aucune ; nil : illisible (caméra pas vue par CoreMediaIO).
    var isInUse: Bool? { get }
    /// Appelé quand `isInUse` change.
    var onChange: (() -> Void)? { get set }
}
