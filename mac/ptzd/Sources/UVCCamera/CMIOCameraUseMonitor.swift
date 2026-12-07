import CoreMediaIO
import Foundation
import PTZCore

/// L'usage de la Tiny 2 vu par macOS : `kCMIODevicePropertyDeviceIsRunningSomewhere` de son appareil CoreMediaIO, reconnu
/// par son identifiant de modèle (« VendorID_13668 ProductID_65272 », les identifiants USB de `UVCCamera`). Lisible sans
/// accès caméra : mesuré le 07/12 depuis un processus sans autorisation (spec caméra coincée § 2).
///
/// Suit la liste des appareils (branchement) et la propriété de la Tiny 2, sur la file principale ; une relecture toutes
/// les `pollInterval` secondes couvre un écouteur qui ne serait pas appelé. Minuterie GCD sur la file principale : ptzd
/// tourne sous `dispatchMain()`, sans boucle d'exécution, où un `Timer` ne se déclencherait jamais.
@MainActor
public final class CMIOCameraUseMonitor: CameraUseMonitor {
    /// Relecture de secours.
    static let pollInterval: TimeInterval = 5

    public private(set) var isInUse: Bool?
    public var onChange: (() -> Void)?

    private let modelMarker: String
    private var device: CMIOObjectID?
    private var deviceListener: CMIOObjectPropertyListenerBlock?
    private var listListener: CMIOObjectPropertyListenerBlock?
    private var timer: (any DispatchSourceTimer)?

    public init(vendorID: UInt16 = UVCCamera.tiny2VendorID, productID: UInt16 = UVCCamera.tiny2ProductID) {
        modelMarker = "VendorID_\(vendorID) ProductID_\(productID)"
    }

    /// Commence le suivi ; l'état initial est lu avant de rendre la main.
    public func start() {
        guard listListener == nil else { return }
        var address = Self.address(kCMIOHardwarePropertyDevices)
        let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.resolve() }
        }
        listListener = block
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &address, DispatchQueue.main, block)
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + Self.pollInterval, repeating: Self.pollInterval)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        source.resume()
        timer = source
        resolve()
    }

    /// Retrouve l'appareil de la Tiny 2 dans la liste (branchement, débranchement), puis relit la propriété.
    private func resolve() {
        let found = Self.devices().first { Self.string($0, kCMIODevicePropertyModelUID)?.contains(modelMarker) == true }
        if found != device {
            if let old = device, let listener = deviceListener {
                var address = Self.address(kCMIODevicePropertyDeviceIsRunningSomewhere)
                CMIOObjectRemovePropertyListenerBlock(old, &address, DispatchQueue.main, listener)
            }
            deviceListener = nil
            device = found
            if let found {
                var address = Self.address(kCMIODevicePropertyDeviceIsRunningSomewhere)
                let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.refresh() }
                }
                deviceListener = block
                CMIOObjectAddPropertyListenerBlock(found, &address, DispatchQueue.main, block)
            }
        }
        refresh()
    }

    private func refresh() {
        let value: Bool? = device.flatMap { Self.uint32($0, kCMIODevicePropertyDeviceIsRunningSomewhere) }.map { $0 != 0 }
        guard value != isInUse else { return }
        isInUse = value
        onChange?()
    }

    // MARK: - CoreMediaIO

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(selector),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
    }

    private static func devices() -> [CMIOObjectID] {
        var address = address(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &size) == 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, size, &used, &ids) == 0 else { return [] }
        return Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.size))
    }

    private static func string(_ object: CMIOObjectID, _ selector: Int) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard CMIOObjectGetPropertyData(object, &address, 0, nil, size, &size, &value) == 0, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func uint32(_ object: CMIOObjectID, _ selector: Int) -> UInt32? {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard CMIOObjectGetPropertyData(object, &address, 0, nil, size, &size, &value) == 0 else { return nil }
        return value
    }
}
