import SwiftUI

/// Le carré jaune de la mise au point au toucher, comme dans l'Appareil photo (spec mise au point § 4) : un cadre fin jaune
/// système d'environ 70 pt, un petit trait au milieu de chaque côté. Il paraît un peu plus grand et se resserre, pulse tant
/// que ptzd cherche, se fige au verrou, clignote deux fois à l'échec. Ce qu'il montre vient de `FocusTouch` ; ici, seulement
/// le dessin et le temps des animations.
struct FocusSquare: View {
    let phase: FocusTouch.Phase

    static let side: CGFloat = 70
    /// Au premier instant, le carré est 1,3 fois plus grand, puis se resserre en 0,25 s.
    static let appearScale: CGFloat = 1.3
    static let appearDuration: TimeInterval = 0.25
    /// Une pulsation par seconde pendant la recherche.
    static let pulsePeriod: TimeInterval = 1
    /// Quatre temps de 0,15 s à l'échec : éteint, allumé, éteint, allumé (deux clignotements dans `failedDuration`).
    static let blinkStep: TimeInterval = FocusTouch.failedDuration / 4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appearedAt = Date()
    /// La phase et son début. Tant que `onChange` ne l'a pas notée, une phase neuve se dessine à son instant zéro : la
    /// première image du clignotement ou de la pulsation n'hérite jamais du temps de la phase d'avant.
    @State private var phaseStart = PhaseStart(phase: nil, at: Date())

    private struct PhaseStart {
        var phase: FocusTouch.Phase?
        var at: Date
    }

    var body: some View {
        TimelineView(.animation(paused: phase == .locked)) { context in
            let now = context.date
            FocusFrame()
                .stroke(Color.yellow, lineWidth: 1.5)
                .frame(width: Self.side, height: Self.side)
                .scaleEffect(scale(at: now))
                .opacity(opacity(at: now))
        }
        .frame(width: Self.side * Self.appearScale, height: Self.side * Self.appearScale)
        .onChange(of: phase, initial: true) {
            phaseStart = PhaseStart(phase: phase, at: Date())
        }
        .accessibilityHidden(true)
    }

    /// Se resserre de 1,3 à 1 au départ (sans mouvement si « Réduire les animations » est activé).
    private func scale(at now: Date) -> CGFloat {
        guard !reduceMotion else { return 1 }
        let progress = min(max(now.timeIntervalSince(appearedAt) / Self.appearDuration, 0), 1)
        let eased = 1 - (1 - progress) * (1 - progress)
        return Self.appearScale - (Self.appearScale - 1) * eased
    }

    private func opacity(at now: Date) -> Double {
        let elapsed = phaseStart.phase == phase ? max(now.timeIntervalSince(phaseStart.at), 0) : 0
        switch phase {
        case .pending, .searching:
            // Pulsation douce entre 100 % et 45 %.
            let wave = 0.5 + 0.5 * cos(2 * .pi * elapsed / Self.pulsePeriod)
            return 0.45 + 0.55 * wave
        case .locked:
            return 1
        case .failed:
            let step = Int(elapsed / Self.blinkStep)
            return step % 2 == 0 ? 0 : 1
        }
    }
}

/// Le cadre et ses quatre petits traits, tournés vers l'intérieur au milieu de chaque côté.
private struct FocusFrame: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        let tick = rect.width * 0.09
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY + tick))
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - tick))
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX + tick, y: rect.midY))
        path.move(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX - tick, y: rect.midY))
        return path
    }
}
