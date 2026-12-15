import CoreMotion
import Foundation
import Observation

/// Niveau électronique (horizon) à partir de l'accéléromètre / gyroscope.
@Observable
final class LevelMonitor {
    /// Inclinaison latérale en degrés, relative à l'horizontale ou la verticale la plus proche.
    var roll: Double = 0
    /// Téléphone à plat (prise de vue en plongée).
    var isFlat = false
    /// Écart à l'horizontale quand le téléphone est à plat (x, y en degrés).
    var flatTilt = CGPoint.zero

    @ObservationIgnored private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let g = motion?.gravity else { return }
            let angle = atan2(g.x, -g.y) * 180 / .pi
            let snapped = angle - (angle / 90).rounded() * 90
            self.roll = snapped
            self.isFlat = abs(g.z) > 0.88
            self.flatTilt = CGPoint(x: asin(max(-1, min(1, g.x))) * 180 / .pi,
                                    y: asin(max(-1, min(1, g.y))) * 180 / .pi)
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}
