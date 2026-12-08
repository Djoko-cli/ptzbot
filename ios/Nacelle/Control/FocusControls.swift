import SwiftUI

/// « VERROUILLAGE AF » : le badge jaune de l'Appareil photo, en haut au centre, tant que la mise au point est verrouillée
/// ou réglée à la main (spec mise au point § 4). Le toucher rend l'autofocus.
struct FocusLockBadge: View {
    let onTap: () -> Void

    static let text = "VERROUILLAGE AF"

    var body: some View {
        Button(action: onTap) {
            Text(Self.text)
                .font(.footnote.weight(.semibold))
                .kerning(0.4)
                .foregroundStyle(.black.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.yellow, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                // Une cible de toucher confortable autour d'un badge discret.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Verrouillage de la mise au point")
        .accessibilityHint("Revient à l'autofocus")
    }
}

/// La réglette de mise au point manuelle (spec mise au point § 4) : verticale, jaune, à gauche de celle du zoom ; la
/// montagne en haut (loin, 0), la fleur en bas (près, 1) ; le bouton « A » au-dessus, entouré quand l'autofocus est actif.
/// Glisser envoie chaque nouvelle valeur entière (0 à 100), comme le zoom ; la pastille suit la valeur verrouillée.
struct FocusSlider: View {
    /// La valeur publiée par ptzd (verrou ou réglage manuel), 0…1 ; nil en autofocus ou en recherche.
    var value: Double?
    var isAuto: Bool
    var isEnabled: Bool
    var onChange: (Double) -> Void
    var onAuto: () -> Void

    @State private var dragStep: Int?
    /// La valeur lâchée, gardée jusqu'à ce que ptzd la publie (ou 1 s) : la pastille ne recule pas d'un cran au lâcher.
    @State private var releasedStep: Int?
    @State private var releaseTimeout: Task<Void, Never>?

    private let height: CGFloat = 200
    private let width: CGFloat = 44
    /// La course de la pastille, entre les deux icônes.
    private let inset: CGFloat = 36
    private let knob: CGFloat = 18

    private var travel: CGFloat {
        height - 2 * inset
    }

    /// La valeur montrée : celle du doigt pendant le glissement, puis la valeur lâchée, sinon celle de ptzd.
    private var shown: Double? {
        (dragStep ?? releasedStep).map { Double($0) / 100 } ?? value
    }

    var body: some View {
        VStack(spacing: 6) {
            autoButton
            track
        }
        .opacity(isEnabled ? 1 : 0.4)
    }

    private var autoButton: some View {
        Button(action: onAuto) {
            Text("A")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.yellow)
                .frame(width: 34, height: 34)
                // La matière des autres boutons : lisible sur une image claire.
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(Color.yellow, lineWidth: isAuto ? 1.5 : 0))
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel("Autofocus")
        .accessibilityValue(isAuto ? "activé" : "désactivé")
        .accessibilityHint(isAuto ? "" : "Rend la mise au point à la caméra")
    }

    private var track: some View {
        ZStack(alignment: .top) {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().stroke(Color.yellow.opacity(0.6), lineWidth: 1.5))
            VStack {
                Image(systemName: "mountain.2.fill")
                Spacer()
                Image(systemName: "camera.macro")
            }
            .font(.footnote)
            .foregroundStyle(Color.yellow.opacity(0.85))
            .padding(.vertical, 11)
            if let shown {
                Circle()
                    .fill(Color.yellow)
                    .frame(width: knob, height: knob)
                    .offset(y: inset + travel * CGFloat(shown) - knob / 2)
            }
        }
        .frame(width: width, height: height)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { gesture in
                    guard isEnabled else { return }
                    let fraction = min(max((gesture.location.y - inset) / travel, 0), 1)
                    let step = Int((fraction * 100).rounded())
                    if step != dragStep {
                        dragStep = step
                        onChange(Double(step) / 100)
                    }
                }
                .onEnded { _ in
                    // Gardée seulement si ptzd n'a pas encore publié cette valeur : sinon elle masquerait une valeur
                    // publiée ensuite (un verrou venu d'un autre iPhone) jusqu'à la fin du délai.
                    let published = value.map { Int(($0 * 100).rounded()) }
                    releasedStep = dragStep == published ? nil : dragStep
                    dragStep = nil
                    releaseTimeout?.cancel()
                    releaseTimeout = Task {
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled else { return }
                        releasedStep = nil
                    }
                }
        )
        .onChange(of: value) {
            // ptzd a rejoint la valeur lâchée : elle reprend la main.
            if let releasedStep, let value, Int((value * 100).rounded()) == releasedStep {
                self.releasedStep = nil
                releaseTimeout?.cancel()
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Mise au point")
        .accessibilityValue(shown.map { "\(Int(($0 * 100).rounded())) sur 100, de loin à près" } ?? (isAuto ? "automatique" : "sans valeur"))
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            let current = Int(((shown ?? 0) * 100).rounded())
            let next = direction == .increment ? min(current + 5, 100) : max(current - 5, 0)
            onChange(Double(next) / 100)
        }
    }
}
