import NacelleProtocol
import Testing
@testable import PTZServer

@Suite("ptzd focus : lecture de la ligne et fin de la commande")
struct FocusCommandTests {
    @Test("Les quatre formes valides")
    func parsesValidForms() {
        #expect(FocusCommand.parse(["at", "0.25", "0.75"]) == .at(x: 0.25, y: 0.75))
        #expect(FocusCommand.parse(["manual", "0.4"]) == .manual(0.4))
        #expect(FocusCommand.parse(["auto"]) == .auto)
        #expect(FocusCommand.parse(["watch"]) == .watch)
    }

    @Test("Hors de 0…1, mal formé ou incomplet : refusé")
    func rejectsInvalidForms() {
        #expect(FocusCommand.parse([]) == nil)
        #expect(FocusCommand.parse(["at", "0.5"]) == nil)
        #expect(FocusCommand.parse(["at", "1.5", "0.5"]) == nil)
        #expect(FocusCommand.parse(["manual", "40"]) == nil)
        #expect(FocusCommand.parse(["manual", "abc"]) == nil)
        #expect(FocusCommand.parse(["auto", "1"]) == nil)
        #expect(FocusCommand.parse(["nan"]) == nil)
        #expect(FocusCommand.parse(["manual", "nan"]) == nil)
    }

    @Test("Résultat : verrouillé pour at, indisponible toujours final, la recherche ne l'est pas")
    func endConditions() {
        #expect(FocusCommand.isFinal(.locked(0.4), for: .at(x: 0.5, y: 0.5)))
        #expect(!FocusCommand.isFinal(.searching, for: .at(x: 0.5, y: 0.5)))
        #expect(FocusCommand.isFinal(.unavailable(.noDetail), for: .at(x: 0.5, y: 0.5)))
        #expect(!FocusCommand.succeeded(.unavailable(.noDetail), for: .at(x: 0.5, y: 0.5)))
        #expect(FocusCommand.succeeded(.manual(0.4), for: .manual(0.4)))
        #expect(!FocusCommand.isFinal(.locked(0.4), for: .watch))
    }
}
