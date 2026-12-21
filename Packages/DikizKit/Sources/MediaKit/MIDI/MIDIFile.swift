import Foundation

/// Standard MIDI File (SMF 0/1/2, also RIFF RMID and .kar) parsed into notes with times in
/// seconds (tempo map applied), plus track names, programs, tempo, meter and key.
struct MIDIFile {
    struct Note: Equatable { var start: Double; var end: Double; var key: UInt8; var velocity: UInt8; var channel: UInt8; var track: Int }
    struct Track { var name: String?; var instrument: String?; var noteCount = 0; var channels = Set<UInt8>() }

    var format = 0
    var division = 480
    var smpte = false
    var tracks: [Track] = []
    var notes: [Note] = []
    var tempos: [(tick: Int, usPerQuarter: Int)] = []
    var timeSignature: String?
    var keySignature: String?
    var programs: [UInt8: UInt8] = [:]   // channel -> first program
    var texts: [String] = []
    var lyricsCount = 0
    /// Karaoke (.kar) header tags in file order: `@K` format, `@L` language, `@T` title lines, `@I` info.
    var karaokeTags: [(tag: Character, text: String)] = []
    /// Syllables from karaoke text events (FF 01 after `@K`).
    var textSyllables = ""
    /// Syllables from lyric meta events (FF 05).
    var lyricEvents = ""
    /// The lyrics shown: many karaoke files carry them twice (`@K` text syllables and FF 05 lyric
    /// events), so one source is used, never both interleaved: the lyric events when there are any.
    var lyrics: String { lyricEvents.isEmpty ? textSyllables : lyricEvents }

    static let maxLyrics = 8_000

    /// Appends one syllable: `\` starts a paragraph, `/` (and CR/LF) a line, the rest joins as is
    /// ("Twin" + "kle " + "twin" + "kle" → "Twinkle twinkle"; the spaces belong to the syllables).
    static func appendSyllable(_ d: [UInt8], to lyrics: inout String) {
        guard lyrics.utf8.count < MIDIFile.maxLyrics else { return }
        let s = String(data: Data(d), encoding: .utf8) ?? String(data: Data(d), encoding: .isoLatin1) ?? ""
        for ch in s {
            switch ch {
            case "\\": lyrics = lyrics.trimmingCharacters(in: .whitespacesAndNewlines); if !lyrics.isEmpty { lyrics += "\n\n" }
            case "/", "\r", "\n", "\r\n": lyrics = lyrics.trimmingCharacters(in: .whitespaces); if !lyrics.isEmpty && !lyrics.hasSuffix("\n") { lyrics += "\n" }
            case let c where c.isASCII && c.asciiValue! < 0x20: break
            default: lyrics.append(ch)
            }
        }
    }
    var duration: Double = 0
    var truncated = false

    static let maxEvents = 2_000_000
    static let maxNotes = 500_000

    var bpm: Double? { tempos.first.map { 60_000_000 / Double(max(1, $0.usPerQuarter)) } }

    /// Varint (max 4 bytes).
    static func varint(_ r: inout BinaryReader) throws -> Int {
        var v = 0
        for _ in 0..<4 {
            let b = try r.u8()
            v = (v << 7) | Int(b & 0x7F)
            if b & 0x80 == 0 { return v }
        }
        throw MediaParseError.invalid("variable-length quantity")
    }

    static func parse(_ data: Data) throws -> MIDIFile {
        var bytes = [UInt8](data)
        if bytes.hasPrefixBytes(Array("RIFF".utf8)) && bytes.hasPrefixBytes(Array("RMID".utf8), at: 8) {
            // RIFF RMID: find the "data" chunk holding the SMF.
            var r = BinaryReader(bytes, offset: 12)
            var found: [UInt8]?
            while r.remaining >= 8 {
                let id = try r.ascii(4)
                let len = Int(try r.u32le())
                if id == "data" { found = Array(try r.take(min(len, r.remaining))); break }
                try r.skip(min(r.remaining, (len + 1) & ~1))
            }
            guard let smf = found else { throw MediaParseError.badMagic("RMID") }
            bytes = smf
        }
        var r = BinaryReader(bytes)
        guard try r.ascii(4) == "MThd" else { throw MediaParseError.badMagic("MIDI") }
        let hlen = Int(try r.u32be())
        guard hlen >= 6 else { throw MediaParseError.invalid("header length") }
        var m = MIDIFile()
        m.format = Int(try r.u16be())
        let ntrks = Int(try r.u16be())
        let div = try r.u16be()
        if div & 0x8000 != 0 {
            m.smpte = true
            let fps = -Int(Int8(bitPattern: UInt8(div >> 8))) // widened first: -Int8(-128) does not fit
            let tpf = Int(div & 0xFF)
            m.division = max(1, fps * tpf)
        } else {
            m.division = max(1, Int(div))
        }
        try r.seek(8 + hlen)
        /// First-in first-out without moving the array: a file may hold 500,000 open notes on one key.
        struct OpenNotes {
            var indices: [Int] = []
            var head = 0
            mutating func popFirst() -> Int? {
                guard head < indices.count else { return nil }
                defer { head += 1 }
                return indices[head]
            }
        }
        struct RawNote { var startTick: Int; var endTick: Int; var key: UInt8; var vel: UInt8; var ch: UInt8; var track: Int }
        var raw: [RawNote] = []
        var events = 0
        var maxTick = 0
        trackLoop: for t in 0..<min(ntrks, 1024) {
            guard r.remaining >= 8 else { m.truncated = true; break }
            let id = try r.ascii(4)
            let len = Int(try r.u32be())
            guard id == "MTrk" else {
                try r.skip(min(len, r.remaining)); continue
            }
            let end = min(r.offset + len, bytes.count)
            if r.offset + len > bytes.count { m.truncated = true }
            var tr = BinaryReader(Array(bytes[r.offset..<end]))
            r.offset = end
            var track = Track()
            var tick = 0
            var running: UInt8 = 0
            var open: [Int: OpenNotes] = [:]   // (ch<<8|key) -> notes waiting for their note-off
            while !tr.atEnd {
                events += 1
                if events > maxEvents { m.truncated = true; break trackLoop }
                guard let delta = try? varint(&tr) else { m.truncated = true; break }
                tick += delta
                guard var status = try? tr.u8() else { break }
                if status < 0x80 {
                    guard running >= 0x80 else { m.truncated = true; break }
                    tr.offset -= 1
                    status = running
                }
                do {
                    switch status {
                    case 0xFF:
                        let type = try tr.u8()
                        let l = try varint(&tr)
                        let d = Array(try tr.take(l))
                        switch type {
                        case 0x51 where d.count == 3:
                            m.tempos.append((tick, Int(d[0]) << 16 | Int(d[1]) << 8 | Int(d[2])))
                        case 0x58 where d.count >= 2 && m.timeSignature == nil:
                            m.timeSignature = "\(d[0])/\(1 << min(Int(d[1]), 6))"
                        case 0x59 where d.count >= 2 && m.keySignature == nil:
                            m.keySignature = MIDIFile.keyName(sf: Int8(bitPattern: d[0]), minor: d[1] == 1)
                        case 0x03:
                            if track.name == nil { track.name = MIDIFile.text(d) }
                        case 0x04:
                            if track.instrument == nil { track.instrument = MIDIFile.text(d) }
                        case 0x01 where d.count >= 2 && d[0] == UInt8(ascii: "@") && "KLTIVW".utf8.contains(d[1]):
                            // .kar header tag ("@KMIDI KARAOKE FILE", "@TTwinkle Twinkle"): shown as fields, not raw.
                            if m.karaokeTags.count < 20, let s = MIDIFile.text(Array(d.dropFirst(2))) {
                                m.karaokeTags.append((Character(Unicode.Scalar(d[1])), s))
                            }
                        case 0x01 where m.karaokeTags.contains { $0.tag == "K" }:
                            MIDIFile.appendSyllable(d, to: &m.textSyllables) // after @K every text event is a syllable
                        case 0x01, 0x02:
                            if m.texts.count < 20, let s = MIDIFile.text(d) { m.texts.append(s) }
                        case 0x05:
                            m.lyricsCount += 1
                            MIDIFile.appendSyllable(d, to: &m.lyricEvents)
                        case 0x2F: break
                        default: break
                        }
                    case 0xF0, 0xF7:
                        let l = try varint(&tr)
                        try tr.skip(l)
                    case 0xF1...0xFE:
                        break // system common/real-time: no data we care about (rare in files)
                    default:
                        running = status
                        let kind = status & 0xF0, ch = status & 0x0F
                        let d1 = try tr.u8()
                        let d2: UInt8 = (kind == 0xC0 || kind == 0xD0) ? 0 : try tr.u8()
                        switch kind {
                        case 0x90 where d2 > 0:
                            if raw.count < maxNotes {
                                open[Int(ch) << 8 | Int(d1), default: OpenNotes()].indices.append(raw.count)
                                raw.append(RawNote(startTick: tick, endTick: -1, key: d1 & 0x7F, vel: d2, ch: ch, track: t))
                                track.noteCount += 1
                                track.channels.insert(ch)
                            } else { m.truncated = true }
                        case 0x80, 0x90:
                            if let i = open[Int(ch) << 8 | Int(d1)]?.popFirst() { raw[i].endTick = tick }
                        case 0xC0:
                            if m.programs[ch] == nil { m.programs[ch] = d1 & 0x7F }
                        default: break
                        }
                    }
                } catch {
                    m.truncated = true
                    break
                }
                maxTick = max(maxTick, tick)
            }
            // Notes never switched off end at the track's last tick.
            for list in open.values { for i in list.indices[list.head...] { raw[i].endTick = max(tick, raw[i].startTick + m.division / 8) } }
            m.tracks.append(track)
        }
        m.tempos.sort { $0.tick < $1.tick }
        let seconds = m.tickToSeconds()
        m.notes = raw.map { Note(start: seconds($0.startTick), end: seconds(max($0.endTick, $0.startTick)), key: $0.key, velocity: $0.vel, channel: $0.ch, track: $0.track) }
        m.notes.sort { $0.start < $1.start }
        m.duration = max(seconds(maxTick), m.notes.map(\.end).max() ?? 0)
        return m
    }

    /// Tick -> seconds using the merged tempo map (default 120 bpm). SMPTE: fixed rate.
    func tickToSeconds() -> (Int) -> Double {
        if smpte { let d = Double(division); return { Double($0) / d } }
        var segments: [(tick: Int, seconds: Double, usPerQuarter: Int)] = [(0, 0, 500_000)]
        for t in tempos {
            let last = segments[segments.count - 1]
            if t.tick == last.tick { segments[segments.count - 1].usPerQuarter = max(1, t.usPerQuarter); continue }
            let s = last.seconds + Double(t.tick - last.tick) * Double(last.usPerQuarter) / 1_000_000 / Double(division)
            segments.append((t.tick, s, max(1, t.usPerQuarter)))
        }
        let div = Double(division)
        return { tick in
            var lo = 0, hi = segments.count - 1
            while lo < hi { let mid = (lo + hi + 1) / 2; if segments[mid].tick <= tick { lo = mid } else { hi = mid - 1 } }
            let s = segments[lo]
            return s.seconds + Double(tick - s.tick) * Double(s.usPerQuarter) / 1_000_000 / div
        }
    }

    static func text(_ d: [UInt8]) -> String? {
        let s = String(data: Data(d), encoding: .utf8) ?? String(data: Data(d), encoding: .isoLatin1)
        let t = s?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return (t?.isEmpty ?? true) ? nil : String(t!.prefix(120))
    }

    static func keyName(sf: Int8, minor: Bool) -> String {
        let majors = ["C♭", "G♭", "D♭", "A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯"]
        let minors = ["A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯", "G♯", "D♯", "A♯"]
        let i = Int(sf) + 7
        guard i >= 0 && i < 15 else { return "?" }
        return minor ? minors[i] + " " + L10n.t("minor") : majors[i] + " " + L10n.t("major")
    }

    /// General MIDI program names (GM1 sound set, 128 entries).
    static let gmPrograms: [String] = [
        "Acoustic Grand Piano", "Bright Acoustic Piano", "Electric Grand Piano", "Honky-tonk Piano", "Electric Piano 1", "Electric Piano 2", "Harpsichord", "Clavinet",
        "Celesta", "Glockenspiel", "Music Box", "Vibraphone", "Marimba", "Xylophone", "Tubular Bells", "Dulcimer",
        "Drawbar Organ", "Percussive Organ", "Rock Organ", "Church Organ", "Reed Organ", "Accordion", "Harmonica", "Tango Accordion",
        "Acoustic Guitar (nylon)", "Acoustic Guitar (steel)", "Electric Guitar (jazz)", "Electric Guitar (clean)", "Electric Guitar (muted)", "Overdriven Guitar", "Distortion Guitar", "Guitar Harmonics",
        "Acoustic Bass", "Electric Bass (finger)", "Electric Bass (pick)", "Fretless Bass", "Slap Bass 1", "Slap Bass 2", "Synth Bass 1", "Synth Bass 2",
        "Violin", "Viola", "Cello", "Contrabass", "Tremolo Strings", "Pizzicato Strings", "Orchestral Harp", "Timpani",
        "String Ensemble 1", "String Ensemble 2", "Synth Strings 1", "Synth Strings 2", "Choir Aahs", "Voice Oohs", "Synth Voice", "Orchestra Hit",
        "Trumpet", "Trombone", "Tuba", "Muted Trumpet", "French Horn", "Brass Section", "Synth Brass 1", "Synth Brass 2",
        "Soprano Sax", "Alto Sax", "Tenor Sax", "Baritone Sax", "Oboe", "English Horn", "Bassoon", "Clarinet",
        "Piccolo", "Flute", "Recorder", "Pan Flute", "Blown Bottle", "Shakuhachi", "Whistle", "Ocarina",
        "Lead 1 (square)", "Lead 2 (sawtooth)", "Lead 3 (calliope)", "Lead 4 (chiff)", "Lead 5 (charang)", "Lead 6 (voice)", "Lead 7 (fifths)", "Lead 8 (bass + lead)",
        "Pad 1 (new age)", "Pad 2 (warm)", "Pad 3 (polysynth)", "Pad 4 (choir)", "Pad 5 (bowed)", "Pad 6 (metallic)", "Pad 7 (halo)", "Pad 8 (sweep)",
        "FX 1 (rain)", "FX 2 (soundtrack)", "FX 3 (crystal)", "FX 4 (atmosphere)", "FX 5 (brightness)", "FX 6 (goblins)", "FX 7 (echoes)", "FX 8 (sci-fi)",
        "Sitar", "Banjo", "Shamisen", "Koto", "Kalimba", "Bagpipe", "Fiddle", "Shanai",
        "Tinkle Bell", "Agogo", "Steel Drums", "Woodblock", "Taiko Drum", "Melodic Tom", "Synth Drum", "Reverse Cymbal",
        "Guitar Fret Noise", "Breath Noise", "Seashore", "Bird Tweet", "Telephone Ring", "Helicopter", "Applause", "Gunshot",
    ]

    func dump() -> String {
        var s = "format: \(format)\ndivision: \(division)\ntracks: \(tracks.count)\nnotes: \(notes.count)\n"
        s += String(format: "duration: %.3f\n", duration)
        if let b = bpm { s += String(format: "bpm: %.1f\n", b) }
        s += "time: \(timeSignature ?? "-")\nkey: \(keySignature ?? "-")\n"
        for (i, t) in tracks.enumerated() { s += "track \(i): \(t.name ?? "-") notes=\(t.noteCount)\n" }
        for ch in programs.keys.sorted() { s += "program ch\(ch + 1)=\(programs[ch]!)\n" }
        for n in notes.prefix(8) { s += String(format: "note %.3f-%.3f key=%d vel=%d ch=%d\n", n.start, n.end, n.key, n.velocity, n.channel) }
        return s
    }
}
