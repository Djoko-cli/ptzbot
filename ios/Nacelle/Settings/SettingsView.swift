import NacelleProtocol
import SwiftUI

/// Réglages : l'adresse du Mac en repli, l'appairage (spec découverte et QR § 8.1) et la réglette de mise au point (spec mise
/// au point § 4).
struct SettingsView: View {
    @Binding var settings: ConnectionSettings
    /// Appliqué tout de suite, comme un interrupteur des Réglages d'iOS : il ne touche pas à la connexion.
    @Binding var focusSliderShown: Bool
    let isPaired: Bool
    let onPair: (PairingLink) -> Void
    let onForget: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ConnectionSettings()
    // Port saisi en texte : un champ lié à un Int ne se met à jour qu'à la validation (Retour ou perte
    // du focus), et le pavé numérique n'a pas de Retour ; « Enregistrer » perdrait la dernière saisie.
    @State private var ptzdPortText = ""
    @State private var confirmForget = false
    @State private var showScanner = false

    /// Les réglages tels que saisis, port compris.
    private var edited: ConnectionSettings {
        var settings = draft
        settings.ptzdPort = ConnectionSettings.port(from: ptzdPortText)
        return settings
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Adresse du Mac (repli)", text: $draft.host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    LabeledContent("Port ptzd") {
                        TextField("1985", text: $ptzdPortText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("Mac")
                } footer: {
                    Text("Retenue à l'appairage. Une adresse locale sert à la maison, et en 4G par la route de sous-réseau du NAS (Tailscale actif sur l'iPhone). Vide : l'app cherche le Mac sur le Wi-Fi.")
                }
                Section {
                    LabeledContent("État", value: isPaired ? "Appairé" : "Non appairé")
                    Button("Scanner le QR code") {
                        showScanner = true
                    }
                    if isPaired {
                        Button("Oublier cet appairage", role: .destructive) {
                            confirmForget = true
                        }
                    }
                } header: {
                    Text("Appairage")
                } footer: {
                    Text("Sur le Mac, ouvrez PTZBot › Appairer un iPhone… pour afficher un QR code, valable 5 min.")
                }
                Section {
                    Toggle("Réglette de mise au point", isOn: $focusSliderShown)
                } header: {
                    Text("Mise au point")
                } footer: {
                    Text("Affiche une réglette jaune à gauche du zoom pour régler la mise au point à la main. Avec ou sans elle, un appui long sur la vidéo fait la mise au point à cet endroit.")
                }
            }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        settings = edited
                        dismiss()
                    }
                    .disabled(!edited.isValid)
                }
            }
            .sheet(isPresented: $showScanner) {
                QRScannerView { link in
                    showScanner = false
                    onPair(link)
                    dismiss()
                }
            }
            .confirmationDialog("Oublier l'appairage ?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Oublier", role: .destructive) {
                    onForget()
                    dismiss()
                }
            } message: {
                Text("Le Mac refusera cet iPhone jusqu'au prochain appairage.")
            }
        }
        .onAppear {
            draft = settings
            ptzdPortText = String(settings.ptzdPort)
        }
    }
}
