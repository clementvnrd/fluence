import FluenceCore
import SwiftUI

/// FLU-152: the microphone a meeting records from, its live level, and a menu to change it.
/// The menu sets the app's one microphone choice (Réglages › Dictée › Microphone), so
/// dictation follows too; a running meeting picks it up within a second.
struct MeetingMicrophoneRow: View {
    /// The mic channel's own level, 0…1. `nil` before recording: nothing is captured until
    /// the user clicks *Enregistrer*, so there is no level to show.
    var level: Float?
    var isSilent = false

    @State private var devices: [AudioInputDevice] = []
    private var settings: Settings { .shared }

    /// The device that records: the chosen one, or the system input standing in for it.
    private var device: AudioInputDevice? {
        let uid = MicrophoneAvailability.inUseUID(
            selectedUID: settings.selectedMicrophoneUID,
            availableUIDs: devices.map(\.id),
            systemDefaultUID: devices.first(where: \.isDefault)?.id
        )
        return devices.first { $0.id == uid }
    }

    private var name: String { device?.name ?? "Micro système" }

    var body: some View {
        Menu {
            MicrophoneChoices(devices: devices)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isSilent ? "mic.slash.fill" : device?.iconName ?? "mic.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isSilent ? DS.Color.amberText : DS.Color.accent)
                    .frame(width: 16)
                Text(name)
                    .font(DS.Font.label)
                    .foregroundStyle(DS.Color.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if isSilent {
                    Text("Aucun son").font(DS.Font.caption.weight(.semibold)).foregroundStyle(DS.Color.amberText)
                } else if let level {
                    MiniWave(isActive: true, level: level, count: 7, maxHeight: 12)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DS.Color.inkSecondary)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30)
            .background {
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .fill(isSilent ? DS.Color.meterAmber.opacity(0.10) : DS.Color.well)
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                            .strokeBorder(isSilent ? DS.Color.meterAmber.opacity(0.55) : DS.Color.seam, lineWidth: 1)
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(isSilent ? "Micro : \(name), aucun son" : "Micro : \(name)")
        .accessibilityHint("Choisir le micro")
        // Read when the row appears and again on hover: a device plugged in since shows up.
        // Listing devices opens no microphone.
        .onAppear { devices = AudioDevices.availableInputDevices() }
        .onHover { if $0 { devices = AudioDevices.availableInputDevices() } }
    }
}
