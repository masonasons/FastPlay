import Foundation

// The settings, as data: the iPhone app's screens (SettingsViewController) and the
// Apple Watch app's (SettingsView) are both made from these. A page for each of the
// desktop Options window's tabs that means something there, in the same order and
// with the same options in each.

#if os(iOS)
import UIKit
#endif

/// One row of a settings screen.
enum SettingRow {
    case toggle(title: String, isOn: () -> Bool, set: (Bool) -> Void)
    /// One of a few named values.
    case choice(title: String, options: [String], selected: () -> Int, set: (Int) -> Void)
    /// A number typed in, kept within `range`.
    case number(title: String, unit: String, range: ClosedRange<Double>, value: () -> Double, set: (Double) -> Void)
    /// A file chosen in the Files app (and Clear, once one is).
    case file(title: String, extensions: [String], name: () -> String, set: (String?) -> Bool)
    case info(title: String, detail: String)
    #if os(iOS)
    /// Opens another screen.
    case screen(title: String, detail: String, symbol: String, make: () -> UIViewController)
    #endif
}

struct SettingSection {
    var title: String?
    var footer: String?
    var rows: [SettingRow]
}

struct SettingsPage {
    let title: String
    let detail: String
    let symbol: String
    let sections: (FPEngine) -> [SettingSection]
}

@MainActor
enum SettingsPages {
    /// The pages, in order
    static let all: [SettingsPage] = {
        var pages = common
        #if os(iOS)
        // Recording after Playback; Auto Sync (a screen of its own) before About
        pages.insert(recording, at: 1)
        pages.insert(SettingsPage(title: "Auto Sync", detail: "Folders synced to this device when FastPlay starts",
                                  symbol: "clock.arrow.2.circlepath") { _ in [] }, at: pages.count - 1)
        #endif
        return pages
    }()


    // Shorthands for an option kept by name (FPSettings)
    private static func toggle(_ title: String, _ name: String) -> SettingRow {
        .toggle(title: title, isOn: { FPEngine.shared.number(forSetting: name) != 0 },
                set: { FPEngine.shared.setNumber($0 ? 1 : 0, forSetting: name) })
    }

    /// A choice among values, each with its name: the option holds the value.
    private static func choice(_ title: String, _ name: String, _ options: [(String, Double)]) -> SettingRow {
        .choice(title: title, options: options.map(\.0),
                selected: { options.firstIndex { $0.1 == FPEngine.shared.number(forSetting: name) } ?? 0 },
                set: { FPEngine.shared.setNumber(options[$0].1, forSetting: name) })
    }

    private static func number(_ title: String, _ name: String, unit: String, _ range: ClosedRange<Double>) -> SettingRow {
        .number(title: title, unit: unit, range: range, value: { FPEngine.shared.number(forSetting: name) },
                set: { FPEngine.shared.setNumber($0, forSetting: name) })
    }

    private static func file(_ title: String, _ name: String, _ extensions: [String]) -> SettingRow {
        .file(title: title, extensions: extensions, name: { FPEngine.shared.fileName(forSetting: name) },
              set: { FPEngine.shared.setFile($0, forSetting: name) })
    }

    /// Spring's or tape's speed, from the speeds comma and period go through
    private static func speed(_ title: String, _ name: String) -> SettingRow {
        choice(title, name, [2, 3, 4, 6, 8, 12, 16, 24, 32].map { ("\($0) times", Double($0)) })
    }

    private static func effect(_ title: String, _ identifier: Int) -> SettingRow {
        .toggle(title: title,
                isOn: { FPEngine.shared.effects.first { $0.identifier == identifier }?.enabled ?? false },
                set: { FPEngine.shared.setEffect(identifier, enabled: $0) })
    }

    private static let common: [SettingsPage] = [
        SettingsPage(title: "Playback", detail: "Volume, remembering, ReplayGain", symbol: "play.circle") { engine in [
            SettingSection(title: nil, footer: nil, rows: [
                toggle("Allow Volume Above 100%", "allowAmplify"),
                toggle("Remember Playback State on Exit", "rememberState"),
                choice("Remember Position if Longer Than", "rememberPosMinutes",
                       [("Off", 0), ("5 minutes", 5), ("10 minutes", 10), ("20 minutes", 20), ("30 minutes", 30),
                        ("45 minutes", 45), ("60 minutes", 60)]),
                toggle("Load All Files in Folder When Opening a Single File", "loadFolder"),
            ] + folderResumeRows() + [
                toggle("Auto-Advance to Next Playlist Item", "autoAdvance"),
                toggle("Shuffle", "shuffle"),
                choice("Repeat", "repeatMode", [("Off", 0), ("One", 1), ("All", 2)]),
                number("Rewind on Pause", "rewindOnPauseMs", unit: "ms", 0...60000),
                number("Jump to End Stops Before the End by", "endJumpSeconds", unit: "seconds", 0...3600),
                choice("Volume Step", "volumeStepPercent",
                       [1, 2, 5, 10, 15, 20, 25].map { ("\($0)%", Double($0)) }),
            ]),
            SettingSection(title: "ReplayGain", footer: "Evens out loudness from the gain saved in a file's tags.", rows: [
                choice("ReplayGain", "replayGainMode", [("Off", 0), ("Track", 1), ("Album", 2)]),
                number("Preamp", "replayGainPreamp", unit: "dB", -20...20),
                toggle("Prevent Clipping", "replayGainPreventClip"),
            ]),
        ] + deviceSections(engine) },
        SettingsPage(title: "Speech", detail: "What FastPlay says", symbol: "speaker.wave.2") { _ in [
            SettingSection(title: nil, footer: "FastPlay speaks through VoiceOver, while it is on.", rows: [
                toggle("Announce Track Changes", "speechTrackChange"),
                toggle("Speak Volume When Adjusted", "speechVolume"),
                toggle("Speak Effect Value When Adjusted", "speechEffect"),
            ]),
        ] },
        SettingsPage(title: "Movement", detail: "The seek amounts", symbol: "arrow.left.arrow.right") { engine in [
            SettingSection(title: "Seek Amounts",
                           footer: "The amounts Seek By goes through. Tracks need more than one track in the " +
                               "playlist, and chapters a file that has them.",
                           rows: engine.seekUnits.map { unit in
                               let id = unit.identifier
                               return .toggle(title: id == 12 ? "1 chapter (if available)" : unit.name,
                                              isOn: { engine.seekUnits.first { $0.identifier == id }?.enabled ?? false },
                                              set: { engine.setSeekUnit(id, enabled: $0) })
                           }),
        ] },
        SettingsPage(title: "Seeking", detail: "Spring and tape seeking", symbol: "forward") { _ in [
            SettingSection(title: "Spring",
                           footer: "In touch mode, Seek Mode chooses spring or tape seeking. Spring plays through the audio at " +
                               "speed while held, the pitch kept, speeding up the longer it's held.",
                           rows: [
                               speed("Top Speed", "springSpeed"),
                               toggle("Speed Up the Longer It's Held", "springWindUp"),
                               number("Doubling Its Speed Every", "springDoublingMs", unit: "ms", 50...5000),
                           ]),
            SettingSection(title: "Tape",
                           footer: "Tape plays faster and higher, like a tape. The tape stop slows what's playing to a standstill " +
                               "before it pauses or stops; the tape start speeds it up from one when it plays again. Times " +
                               "are 50 to 5000 milliseconds.",
                           rows: [
                               speed("Speed", "tapeSpeed"),
                               toggle("Spin Up When Held", "tapeSpinUp"),
                               number("Spin-Up Time", "tapeSpinUpMs", unit: "ms", 50...5000),
                               toggle("Wind Down When Let Go", "tapeSpinDown"),
                               number("Wind-Down Time", "tapeSpinDownMs", unit: "ms", 50...5000),
                               toggle("Tape Stop When Pausing", "tapeStopOnPause"),
                               toggle("Tape Stop When Stopping", "tapeStopOnStop"),
                               number("Tape Stop Length", "tapeStopMs", unit: "ms", 50...5000),
                               toggle("Tape Start When Playing", "tapeStartOnPlay"),
                               number("Tape Start Length", "tapeStartMs", unit: "ms", 50...5000),
                           ]),
        ] },
        SettingsPage(title: "Effects", detail: "Which effects are on", symbol: "slider.horizontal.3") { _ in [
            SettingSection(title: "Stream Effects",
                           footer: "With Wrap Around the Effect List on, the player's Effect control goes from the " +
                               "last effect to the first, and back.",
                           rows: [
                               effect("Volume (0 to 400%)", 0),
                               effect("Pitch (-12 to +12 semitones)", 1),
                               effect("Tempo (-50% to +100%)", 2),
                               effect("Playback Rate (0.5x to 2x)", 3),
                               choice("Rate Step", "rateStepMode", [("0.01x", 0), ("Semitone", 1)]),
                               toggle("Wrap Around the Effect List", "wrapEffects"),
                           ]),
            SettingSection(title: "DSP Effects",
                           footer: "The player's Effect control goes through the settings of the effects that are on. " +
                               "Convolution reverb needs an impulse response file.",
                           rows: [
                               choice("Reverb", "reverbAlgorithm", [("Off", 0), ("Simple", 1), ("Advanced", 2)]),
                               effect("Echo", 101),
                               effect("EQ (Bass, Mid, Treble)", 102),
                               effect("Compressor", 103),
                               effect("Normalizer (a steady level)", 108),
                               effect("Stereo Width (0 to 200%)", 104),
                               effect("Center Cancel (-100 to +100%)", 105),
                               effect("3D Audio (HRTF, Binaural)", 107),
                               effect("Convolution Reverb", 106),
                               file("Impulse Response File", "convolutionIR", ["wav", "flac", "ogg", "mp3"]),
                           ]),
        ] },
        SettingsPage(title: "Advanced", detail: "Buffer, tempo algorithm, live streams", symbol: "gearshape.2") { engine in [
            SettingSection(title: "Audio Buffer",
                           footer: "How far ahead audio is prepared: lower answers effect changes sooner, higher is safer.",
                           rows: [
                               choice("Buffer Size", "bufferSize", [100, 200, 300, 500, 1000, 2000].map { ("\($0) ms", Double($0)) }),
                           ]),
            SettingSection(title: "Tempo and Pitch",
                           footer: "Speedy is made for speech, Signalsmith for music. A change applies on the next file.",
                           rows: [
                               choice("Tempo and Pitch Algorithm", "tempoAlgorithm", [("Speedy (Google)", 1), ("Signalsmith Stretch", 2)]),
                           ]),
            SettingSection(title: "EQ Frequencies", footer: "Changes apply the next time the EQ is turned on.", rows: [
                number("Bass", "eqBassFreq", unit: "Hz", 20...500),
                number("Mid", "eqMidFreq", unit: "Hz", 200...5000),
                number("Treble", "eqTrebleFreq", unit: "Hz", 2000...20000),
            ]),
            SettingSection(title: nil,
                           footer: "A live stream kept for rewinding takes about 1 MB a minute at 128 kbps. " +
                               "Applies to streams opened after.",
                           rows: [
                               toggle("Smooth Seeking", "smoothSeek"),
                               toggle("Allow Rewinding and Pausing Live Streams", "liveRewind"),
                               choice("Rewind Length", "liveRewindMinutes",
                                      [5, 10, 15, 30, 60, 120].map { ("\($0) minutes", Double($0)) }),
                           ]),
        ] },
        SettingsPage(title: "Speedy", detail: "The speech speedup", symbol: "hare") { _ in [
            SettingSection(title: nil,
                           footer: "Speedy uses a nonlinear speedup made for speech: it compresses vowels more than " +
                               "consonants, for clarity.",
                           rows: [toggle("Enable Nonlinear Speedup", "speedyNonlinear")]),
        ] },
        SettingsPage(title: "Signalsmith", detail: "The music time stretch", symbol: "waveform") { _ in [
            SettingSection(title: nil,
                           footer: "Changes apply on the next file. A higher tonality limit keeps more harmonics " +
                               "when shifting pitch: 0 for automatic, 4000 to 8000 for speech, 8000 to 16000 for music.",
                           rows: [
                               choice("Quality Preset", "ssPreset", [("Default", 0), ("Cheaper", 1)]),
                               number("Tonality Limit", "ssTonalityLimit", unit: "Hz", 0...20000),
                           ]),
        ] },
        SettingsPage(title: "MIDI", detail: "SoundFont and voices", symbol: "pianokeys") { _ in [
            SettingSection(title: nil, footer: "MIDI files play through the SoundFont chosen here.", rows: [
                file("SoundFont", "midiSoundFont", ["sf2", "sf3", "dls"]),
                number("Max Voices", "midiMaxVoices", unit: "", 1...1000),
                toggle("Sinc Interpolation (Higher Quality, More CPU)", "midiSincInterp"),
            ]),
        ] },
        SettingsPage(title: "About", detail: "Version and audio engine", symbol: "info.circle") { engine in [
            SettingSection(title: nil, footer: nil, rows: [
                .info(title: "Version", detail: engine.version),
                .info(title: "Audio Engine", detail: engine.engineInfo),
            ]),
        ] },
    ]

    #if os(iOS)
    private static func folderResumeRows() -> [SettingRow] {
        [.toggle(title: "Play All Resumes Where You Left Off", isOn: { FolderResume.enabled },
                 set: { FolderResume.enabled = $0 })]
    }

    private static func deviceSections(_ engine: FPEngine) -> [SettingSection] {
        [
			SettingSection(title: "Lock Screen and Headphones",
				footer: "Rewind and fast-forward use the player's selected Seek By amount, including tracks " +
					"or chapters when selected. Changes to Seek By apply here too.",
				rows: [
					.toggle(title: "Use Rewind and Fast-Forward", isOn: { engine.remoteSeekControls },
						set: { engine.remoteSeekControls = $0 }),
				]),
            SettingSection(title: "This Device",
                           footer: "With Mix With Others on, FastPlay plays alongside other apps instead of " +
                               "stopping them, and the lock screen and headphone controls go to the other app. " +
                               "With Keep Screen On on, the screen does not dim and lock by itself while FastPlay " +
                               "is in front.",
                           rows: [
                               .toggle(title: "Mix With Others", isOn: { engine.mixWithOthers },
                                       set: { engine.mixWithOthers = $0 }),
                               .toggle(title: "Keep Screen On", isOn: { KeepScreenOn.enabled },
                                       set: { KeepScreenOn.enabled = $0 }),
                           ]),
        ]
    }

    private static let recording =
        SettingsPage(title: "Recording", detail: "Format and bitrate", symbol: "record.circle") { _ in [
            SettingSection(title: nil,
                           footer: "The Record button in the player records what is playing into the Recordings " +
                               "folder of FastPlay's files. The bitrate applies to MP3 and Ogg Vorbis. With Record " +
                               "With Effects off, recordings have the sound before the effects (tempo, pitch and " +
                               "rate still apply).",
                           rows: [
                               choice("Format", "recordFormat", [("WAV", 0), ("MP3", 1), ("Ogg Vorbis", 2), ("FLAC", 3)]),
                               choice("Bitrate", "recordBitrate", [128, 192, 256, 320].map { ("\($0) kbps", Double($0)) }),
                               toggle("Record With Effects", "recordEffects"),
                           ]),
        ] }
    #else
    // The iPhone's alone: resuming folders, the lock screen, mixing, the screen
    private static func folderResumeRows() -> [SettingRow] { [] }
    private static func deviceSections(_ engine: FPEngine) -> [SettingSection] { [] }
    #endif
}
