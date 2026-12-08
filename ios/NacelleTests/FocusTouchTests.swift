import CoreGraphics
import NacelleProtocol
import Testing
@testable import Nacelle

@MainActor
@Suite("Carré de la mise au point au toucher")
struct FocusTouchTests {
    let scheduler = FakeScheduler()
    let first = CGPoint(x: 0.3, y: 0.6)
    let second = CGPoint(x: 0.8, y: 0.2)

    private func make() -> FocusTouch {
        FocusTouch(scheduler: scheduler)
    }

    /// Un carré en recherche au point `first`, ptzd ayant dit « recherche ».
    private func searching() -> FocusTouch {
        let touch = make()
        touch.tapped(at: first, current: .auto)
        touch.stateChanged(.searching)
        return touch
    }

    @Test("Appui : le carré paraît tout de suite au point touché, en attente de ptzd")
    func tapShowsPending() {
        let touch = make()
        #expect(touch.square == nil)
        touch.tapped(at: first, current: .auto)
        #expect(touch.square?.point == first)
        #expect(touch.square?.phase == .pending)
    }

    @Test("Recherche puis verrou : le carré pulse, se fige, puis disparaît 2 s après le verrou")
    func searchThenLock() {
        let touch = searching()
        #expect(touch.square?.phase == .searching)
        scheduler.advance(by: 1.9)
        #expect(touch.square?.phase == .searching)
        touch.stateChanged(.locked(0.25))
        #expect(touch.square?.phase == .locked)
        #expect(touch.square?.point == first)
        scheduler.advance(by: 1.9)
        #expect(touch.square?.phase == .locked)
        scheduler.advance(by: 0.2)
        #expect(touch.square == nil)
    }

    @Test("Échec publié (zone sans détail, vidéo arrêtée, raison inconnue) : le carré clignote, puis disparaît",
          arguments: [FocusUnavailableReason.noDetail, .videoStopped, .unknown])
    func failure(reason: FocusUnavailableReason) {
        let touch = searching()
        touch.stateChanged(.unavailable(reason))
        #expect(touch.square?.phase == .failed)
        scheduler.advance(by: FocusTouch.failedDuration - 0.01)
        #expect(touch.square?.phase == .failed)
        scheduler.advance(by: 0.02)
        #expect(touch.square == nil)
    }

    @Test("Un état d'avant l'appui (verrou, échec, manuel) ne compte pas tant que ptzd n'a pas dit « recherche »")
    func staleStateIgnored() {
        let touch = make()
        touch.tapped(at: first, current: .locked(0.4))
        touch.stateChanged(.locked(0.4))
        #expect(touch.square?.phase == .pending)
        touch.stateChanged(.unavailable(.noDetail))
        #expect(touch.square?.phase == .pending)
        touch.stateChanged(.manual(0.1))
        #expect(touch.square?.phase == .pending)
        touch.stateChanged(.auto)
        #expect(touch.square?.phase == .pending)
        touch.stateChanged(.searching)
        touch.stateChanged(.locked(0.6))
        #expect(touch.square?.phase == .locked)
    }

    @Test("Appui pendant une recherche (ptzd ne republie pas « recherche ») : le verrou suivant termine le nouveau carré")
    func tapDuringSearch() throws {
        let touch = searching()
        let before = try #require(touch.square?.id)
        touch.tapped(at: second, current: .searching)
        #expect(touch.square?.point == second)
        #expect(touch.square?.phase == .searching)
        #expect(touch.square?.id != before)
        touch.stateChanged(.locked(0.7))
        #expect(touch.square?.phase == .locked)
        #expect(touch.square?.point == second)
    }

    @Test("Nouvel appui pendant que le carré s'estompe : nouveau carré, que les minuteries de l'ancien ne touchent pas")
    func newTapIgnoresOldTimers() {
        let touch = searching()
        touch.stateChanged(.locked(0.2))
        scheduler.advance(by: 1.5)
        touch.tapped(at: second, current: .locked(0.2))
        // L'ancien carré devait disparaître à 2 s : sans effet sur le nouveau.
        scheduler.advance(by: 0.6)
        #expect(touch.square?.point == second)
        #expect(touch.square?.phase == .pending)
        // Le délai d'attente du nouveau carré court depuis son appui (1,5 s) : 3 s, soit 4,5 s.
        scheduler.advance(by: 2.3)
        #expect(touch.square?.phase == .pending)
        scheduler.advance(by: 0.2)
        #expect(touch.square == nil)
    }

    @Test("Nouvel appui pendant le clignotement d'un échec : le nouveau carré reste")
    func newTapAfterFailure() {
        let touch = searching()
        touch.stateChanged(.unavailable(.noDetail))
        touch.tapped(at: second, current: .unavailable(.noDetail))
        scheduler.advance(by: FocusTouch.failedDuration + 0.1)
        #expect(touch.square?.point == second)
        #expect(touch.square?.phase == .pending)
    }

    @Test("Rien de ptzd 3 s après l'appui (message perdu, connexion coupée) : le carré disparaît sans clignoter")
    func startTimeout() {
        let touch = make()
        touch.tapped(at: first, current: .auto)
        scheduler.advance(by: FocusTouch.startTimeout - 0.1)
        #expect(touch.square?.phase == .pending)
        scheduler.advance(by: 0.2)
        #expect(touch.square == nil)
    }

    @Test("Recherche de plus de 10 s : le carré disparaît ; le délai court dès l'appui si ptzd cherchait déjà")
    func searchTimeout() {
        let touch = searching()
        scheduler.advance(by: FocusTouch.searchTimeout - 0.1)
        #expect(touch.square?.phase == .searching)
        scheduler.advance(by: 0.2)
        #expect(touch.square == nil)
        touch.tapped(at: second, current: .searching)
        scheduler.advance(by: FocusTouch.searchTimeout - 0.1)
        #expect(touch.square?.phase == .searching)
        scheduler.advance(by: 0.2)
        #expect(touch.square == nil)
    }

    @Test("Le délai de recherche ne coupe pas un verrou déjà affiché")
    func searchTimeoutAfterLock() {
        let touch = searching()
        touch.stateChanged(.locked(0.5))
        scheduler.advance(by: 1)
        // Le verrou s'estompe à 2 s ; rien d'autre ne doit le retirer avant.
        #expect(touch.square?.phase == .locked)
    }

    @Test("Vie privée, caméra débranchée ou état perdu : le carré disparaît sans clignoter, à chaque étape",
          arguments: [FocusState?.some(.unavailable(.privacy)), .some(.unavailable(.noCamera)), .none])
    func clearedWhenUnavailable(state: FocusState?) {
        let pending = make()
        pending.tapped(at: first, current: .auto)
        pending.stateChanged(state)
        #expect(pending.square == nil)

        let inSearch = searching()
        inSearch.stateChanged(state)
        #expect(inSearch.square == nil)

        let locked = searching()
        locked.stateChanged(.locked(0.3))
        locked.stateChanged(state)
        #expect(locked.square == nil)
    }

    @Test("Recherche interrompue par un autre ordre (autofocus, réglette) : le carré disparaît sans clignoter",
          arguments: [FocusState.auto, .manual(0.4)])
    func cancelledByOtherOrder(state: FocusState) {
        let touch = searching()
        touch.stateChanged(state)
        #expect(touch.square == nil)
    }

    @Test("Refus immédiat de ptzd (vie privée, caméra absente) : le carré en attente disparaît",
          arguments: [ErrorCode.privacyActive, .cameraAbsent])
    func refusedWhilePending(code: ErrorCode) {
        let touch = make()
        touch.tapped(at: first, current: .auto)
        touch.errorReceived(code)
        #expect(touch.square == nil)
    }

    @Test("Erreur d'un autre ordre pendant l'attente (zoom refusé, message mal formé) : le carré reste, ptzd va chercher",
          arguments: [ErrorCode.uvcFailed, .badMessage])
    func unrelatedErrorWhilePending(code: ErrorCode) {
        let touch = make()
        touch.tapped(at: first, current: .auto)
        touch.errorReceived(code)
        #expect(touch.square?.phase == .pending)
        touch.stateChanged(.searching)
        #expect(touch.square?.phase == .searching)
    }

    @Test("Une erreur pendant la recherche ne change rien : l'échec se lit dans l'état publié, qui la précède")
    func errorDuringSearch() {
        let touch = searching()
        touch.errorReceived(.uvcFailed)
        #expect(touch.square?.phase == .searching)
        touch.stateChanged(.unavailable(.noDetail))
        #expect(touch.square?.phase == .failed)
    }

    @Test("clear() retire le carré, et ses minuteries n'ont plus d'effet")
    func clear() {
        let touch = searching()
        scheduler.advance(by: 6)
        touch.clear()
        #expect(touch.square == nil)
        touch.tapped(at: second, current: .auto)
        touch.stateChanged(.searching)
        // Le délai de l'ancien carré tombait à 10 s, celui du nouveau tombe à 16 s.
        scheduler.advance(by: 5)
        #expect(touch.square?.phase == .searching)
        #expect(touch.square?.point == second)
    }
}
