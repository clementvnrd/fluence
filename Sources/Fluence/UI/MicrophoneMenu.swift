import CoreAudio
import FluenceCore
import SwiftUI

/// « Choisir un micro » (FLU-37): the microphone list in a menu, right where the problem is
/// shown — the main window's « débranché » banner and the onboarding's « Aucun son reçu ».
/// The same choice as Réglages › Dictée › Microphone (`Settings.selectMicrophone`).
struct MicrophoneMenu: View {
    var height: CGFloat = 26
    @State private var devices: [AudioInputDevice] = []

    var body: some View {
        Menu {
            MicrophoneChoices(devices: devices)
        } label: {
            // CapButton's look, as a menu.
            HStack(spacing: 6) {
                Image(systemName: "mic").font(.system(size: 11, weight: .semibold))
                Text("Choisir un micro").font(DS.Font.label).lineLimit(1)
            }
            .foregroundStyle(DS.Color.ink)
            .padding(.horizontal, DS.Space.base)
            .frame(height: height)
            .background {
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .fill(DS.Color.cap)
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                            .strokeBorder(DS.Color.seam, lineWidth: 1)
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        // The list is read when the menu can be opened, and again on every appearance: a
        // device plugged in since shows up.
        .onAppear { devices = AudioDevices.availableInputDevices() }
        .onHover { if $0 { devices = AudioDevices.availableInputDevices() } }
    }
}

/// The items of every microphone menu (FLU-152): « Système (par défaut) », then the devices,
/// a checkmark on the choice. Picking one sets the app's single microphone choice.
struct MicrophoneChoices: View {
    let devices: [AudioInputDevice]
    private var settings: Settings { .shared }

    private var isSystem: Bool {
        MicrophoneAvailability.state(selectedUID: settings.selectedMicrophoneUID, availableUIDs: []) == .system
    }

    var body: some View {
        Button {
            settings.selectMicrophone(nil)
        } label: {
            if isSystem { Label("Système (par défaut)", systemImage: "checkmark") } else { Text("Système (par défaut)") }
        }
        if !devices.isEmpty {
            Divider()
            ForEach(devices) { device in
                Button {
                    settings.selectMicrophone(device)
                } label: {
                    if settings.selectedMicrophoneUID == device.id {
                        Label(device.name, systemImage: "checkmark")
                    } else {
                        Text(device.name)
                    }
                }
            }
        }
    }
}

/// « Micro : <device in use> › », first in the menu bar's menu (FLU-158): the same choices as
/// Réglages, so dictation and a running meeting follow.
struct MenuBarMicrophoneMenu: View {
    private let inputs = InputDevices.shared

    var body: some View {
        let device = MicrophoneName.inUse(inputs.list, selectedUID: Settings.shared.selectedMicrophoneUID)
        Menu {
            MicrophoneChoices(devices: inputs.list)
        } label: {
            Label("Micro : \(device?.name ?? "Micro système")", systemImage: device?.iconName ?? "mic.fill")
        }
    }
}

/// The input devices, kept current by CoreAudio (FLU-158): the menu bar's menu is built ahead
/// of time, so it cannot list the devices as it opens. Listing devices opens no microphone.
@MainActor
@Observable
final class InputDevices {
    static let shared = InputDevices()
    private(set) var list = AudioDevices.availableInputDevices()

    private init() {
        // A device plugged in or removed, or another system input chosen in Réglages Système.
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            Task { @MainActor in InputDevices.shared.list = AudioDevices.availableInputDevices() }
        }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var address = CoreAudioObjects.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        }
    }
}
