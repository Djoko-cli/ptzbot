import SwiftUI
import UIKit

/// La surface de gestes posée sur la vidéo : un seul `UIView` transparent qui range les doigts entre le zoom et le tap.
///
/// Pourquoi UIKit : SwiftUI ne sait pas faire reconnaître ensemble un pincement et un glissement dont on règle le nombre
/// de doigts (`DragGesture` se disputerait le toucher avec le tap du mode épuré), ni dire qu'un tap simple attend
/// l'échec d'un double tap. Ici :
/// - pincement et glissement se reconnaissent ensemble, donc on zoome et on déplace d'un même mouvement ;
/// - le glissement se fait à un ou deux doigts : à deux, toujours ; à un seul, seulement quand l'image est agrandie (à 1×
///   il n'y a rien à déplacer, et le doigt seul ne fait rien) ;
/// - le double tap revient à l'image entière ;
/// - le tap simple (masquer ou rendre l'interface) attend que le double tap échoue, donc un double tap ne le déclenche pas ;
/// - l'appui long (0,5 s, doigt immobile à moins de 10 pt) fait la mise au point au point touché ; les deux taps attendent
///   son échec, qui tombe dès que le doigt se lève ou bouge : aucun retard ajouté. Là où il n'a rien à faire (mise au point
///   indisponible, bande noire, avant la première image), il échoue au moment de commencer (`gestureRecognizerShouldBegin`) :
///   un toucher tenu redevient un tap. Il se reconnaît avec le pincement et le glissement : un doigt posé une demi-seconde
///   puis rejoint par un second, ou qui glisse ensuite, zoome ou déplace l'image comme avant.
/// Le joystick, le curseur de zoom et les boutons sont des vues SwiftUI posées au-dessus : un toucher qui commence sur eux
/// n'arrive jamais ici ; et un tap n'est pas un glissement (le tap tient en place, le glissement commence après un
/// déplacement de quelques points).
struct VideoGestureSurface: UIViewRepresentable {
    /// L'étiquette VoiceOver : ce que fait l'activation (le tap du mode épuré).
    var label: String
    /// L'image est agrandie : VoiceOver propose « Revenir à l'image entière » et lit le facteur.
    var zoomValue: String?
    var onTap: @MainActor () -> Void
    var onDoubleTap: @MainActor () -> Void
    /// Rapport du pas de pincement, point de contact (centre des doigts) et taille de la vue.
    var onPinch: @MainActor (_ factor: CGFloat, _ anchor: CGPoint, _ viewSize: CGSize) -> Void
    /// Un glissement de ce nombre de doigts doit-il déplacer l'image ? (un doigt : seulement si elle est agrandie)
    var acceptsPan: @MainActor (_ touchCount: Int) -> Bool
    /// Déplacement des doigts depuis l'appel précédent, et taille de la vue.
    var onPan: @MainActor (_ translation: CGSize, _ viewSize: CGSize) -> Void
    /// Un geste de zoom commence (vrai) ou finit (faux, y compris annulé par le système).
    var onZoomGesture: @MainActor (_ active: Bool) -> Void
    /// L'appui long est disponible (ptzd assez récent, connecté, caméra là, hors vie privée).
    var acceptsLongPress: Bool
    /// Le point de la vue montre-t-il l'image (pas une bande noire, une image déjà reçue) ?
    var isFocusTarget: @MainActor (_ location: CGPoint, _ viewSize: CGSize) -> Bool
    /// Appui long reconnu : point du doigt et taille de la vue.
    var onLongPress: @MainActor (_ location: CGPoint, _ viewSize: CGSize) -> Void

    static let resetActionName = "Revenir à l'image entière"
    static let focusActionName = "Mise au point au centre"
    /// Comme l'Appareil photo : une demi-seconde, et un doigt qui ne bouge pas de plus de 10 points.
    static let longPressDuration: TimeInterval = 0.5
    static let longPressMovement: CGFloat = 10

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> SurfaceView {
        let view = SurfaceView()
        let coordinator = context.coordinator

        let pinch = UIPinchGestureRecognizer(target: coordinator, action: #selector(Coordinator.pinched(_:)))
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.panned(_:)))
        // Un ou deux doigts : `acceptsPan` écarte le doigt seul quand l'image n'est pas agrandie.
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 2
        let doubleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped(_:)))
        singleTap.require(toFail: doubleTap)
        let longPress = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.longPressed(_:)))
        longPress.minimumPressDuration = Self.longPressDuration
        longPress.allowableMovement = Self.longPressMovement
        // Un appui tenu ne doit pas aussi masquer l'interface ni revenir à l'image entière au lever du doigt.
        singleTap.require(toFail: longPress)
        doubleTap.require(toFail: longPress)

        for recognizer in [pinch, pan, doubleTap, singleTap, longPress] {
            recognizer.delegate = coordinator
            view.addGestureRecognizer(recognizer)
        }
        coordinator.pinch = pinch
        coordinator.pan = pan
        coordinator.longPress = longPress

        view.backgroundColor = .clear
        view.isAccessibilityElement = true
        view.accessibilityTraits = .button
        view.onActivate = { [coordinator] in coordinator.parent.onTap() }
        return view
    }

    func updateUIView(_ view: SurfaceView, context: Context) {
        context.coordinator.parent = self
        view.accessibilityLabel = label
        view.accessibilityValue = zoomValue
        var actions: [UIAccessibilityCustomAction] = []
        if zoomValue != nil {
            actions.append(UIAccessibilityCustomAction(name: Self.resetActionName) { [coordinator = context.coordinator] _ in
                MainActor.assumeIsolated { coordinator.parent.onDoubleTap() }
                return true
            })
        }
        if acceptsLongPress {
            // VoiceOver : la mise au point au centre de ce qui est affiché ; sans image à viser, l'action dit qu'elle n'a rien fait.
            actions.append(UIAccessibilityCustomAction(name: Self.focusActionName) { [coordinator = context.coordinator, weak view] _ in
                MainActor.assumeIsolated {
                    guard let view else { return false }
                    let size = view.bounds.size
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let parent = coordinator.parent
                    guard parent.acceptsLongPress, parent.isFocusTarget(center, size) else { return false }
                    parent.onLongPress(center, size)
                    return true
                }
            })
        }
        view.accessibilityCustomActions = actions.isEmpty ? nil : actions
    }

    /// La vue : transparente, et activable par VoiceOver comme un tap.
    final class SurfaceView: UIView {
        var onActivate: (@MainActor () -> Void)?

        override func accessibilityActivate() -> Bool {
            onActivate?()
            return true
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: VideoGestureSurface
        weak var pinch: UIPinchGestureRecognizer?
        weak var pan: UIPanGestureRecognizer?
        weak var longPress: UILongPressGestureRecognizer?
        /// Nombre de doigts au dernier pas du glissement : quand il change, le centre des doigts saute.
        private var panTouchCount = 0

        init(_ parent: VideoGestureSurface) {
            self.parent = parent
        }

        @objc func pinched(_ recognizer: UIPinchGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began, .changed:
                // Par petits pas : le facteur depuis le dernier appel, au centre actuel des doigts.
                let factor = recognizer.scale
                recognizer.scale = 1
                parent.onZoomGesture(true)
                parent.onPinch(factor, recognizer.location(in: view), view.bounds.size)
            case .ended, .cancelled, .failed:
                parent.onZoomGesture(false)
            default:
                break
            }
        }

        @objc func panned(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view else { return }
            switch recognizer.state {
            case .began, .changed:
                let touches = recognizer.numberOfTouches
                if recognizer.state == .began { panTouchCount = touches }
                let translation = recognizer.translation(in: view)
                recognizer.setTranslation(.zero, in: view)
                // Un doigt de plus ou de moins : le centre des doigts saute, on repart de là sans déplacer l'image.
                // Un doigt seul sur l'image entière : rien à déplacer, et pas d'indicateur.
                guard touches == panTouchCount, parent.acceptsPan(touches) else {
                    panTouchCount = touches
                    return
                }
                parent.onZoomGesture(true)
                parent.onPan(CGSize(width: translation.x, height: translation.y), view.bounds.size)
            case .ended, .cancelled, .failed:
                panTouchCount = 0
                parent.onZoomGesture(false)
            default:
                break
            }
        }

        @objc func doubleTapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            parent.onDoubleTap()
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            parent.onTap()
        }

        /// Dès la reconnaissance (0,5 s), pas au lever du doigt : le carré paraît sous le doigt encore posé.
        @objc func longPressed(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began, let view = recognizer.view else { return }
            parent.onLongPress(recognizer.location(in: view), view.bounds.size)
        }

        /// L'appui long ne commence que s'il a quelque chose à faire ; sinon il échoue, et les taps qui l'attendent restent
        /// libres (un toucher tenu masque toujours l'interface en vie privée ou dans une bande noire).
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === longPress, let view = gestureRecognizer.view else { return true }
            return parent.acceptsLongPress
                && parent.isFocusTarget(gestureRecognizer.location(in: view), view.bounds.size)
        }

        /// Pincement et glissement se reconnaissent ensemble, et l'appui long avec chacun d'eux (un doigt tenu puis rejoint ou
        /// déplacé zoome ou glisse comme avant) ; les taps, eux, ne se reconnaissent avec rien.
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            let pair: (UIGestureRecognizer?, UIGestureRecognizer?) -> Bool = { a, b in
                (gestureRecognizer === a && other === b) || (gestureRecognizer === b && other === a)
            }
            return pair(pinch, pan) || pair(longPress, pinch) || pair(longPress, pan)
        }
    }
}
