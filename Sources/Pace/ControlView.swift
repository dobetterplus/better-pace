import SwiftUI

/// "On Air" look: matte black camera-gear panel, DoBetter gold as the one accent, tally red when live.
enum Skin {
    static let bg = Color(red: 0.047, green: 0.047, blue: 0.055)
    static let panel = Color(red: 0.086, green: 0.086, blue: 0.098)
    static let well = Color(red: 0.03, green: 0.03, blue: 0.035)
    static let edge = Color(white: 1, opacity: 0.08)
    static let text = Color(white: 0.93)
    static let dim = Color(white: 0.55)
    static let faint = Color(white: 0.32)
    static let gold = Color(red: 0.988, green: 0.737, blue: 0.016)
    static let tally = Color(red: 1.0, green: 0.2, blue: 0.16)
    static let label = Font.system(size: 10, weight: .semibold).width(.expanded)
}

struct ControlView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            topBar
            HStack(spacing: 0) {
                editor
                    .frame(minWidth: 360, maxWidth: .infinity)
                Rectangle().fill(Skin.edge).frame(width: 1)
                sidebar
                    .frame(width: 350)
            }
        }
        .background(Skin.bg)
        .ignoresSafeArea(.container, edges: .top)
        .foregroundStyle(Skin.text)
        .tint(Skin.gold)
        .preferredColorScheme(.dark)
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 14) {
            Text("BETTER PACE")
                .font(.system(size: 13, weight: .heavy).width(.expanded))
                .kerning(3)
                .foregroundStyle(Skin.gold)
            Rectangle().fill(Skin.edge).frame(width: 1, height: 16)
            Text(state.fileURL?.deletingPathExtension().lastPathComponent ?? "No script open")
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
            if state.edited {
                Text("EDITED").font(Skin.label).kerning(1).foregroundStyle(Skin.gold)
            }
            Spacer()
        }
        .padding(.leading, 96)      // clear the window's traffic-light buttons
        .padding(.trailing, 16)
        .frame(height: 52)
        .background(Skin.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(Skin.edge).frame(height: 1) }
    }

    // MARK: - Script editor

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SectionLabel("SCRIPT")
                Spacer()
                GearButton(title: "OPEN", action: state.showOpenPanel)
                GearButton(title: "SAVE", action: state.save).disabled(!state.edited).opacity(state.edited ? 1 : 0.4)
            }
            TextEditor(text: $state.text)
                .font(.system(size: 15))
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(10)
                .background(Skin.well)
                .overlay(Rectangle().stroke(Skin.edge))
            Text("Blank line = new take  ·  [brackets] = note to yourself, never waited on  ·  Esc leaves the editor")
                .font(.system(size: 11))
                .foregroundStyle(Skin.faint)
        }
        .padding(16)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 18) {
                TallyButton(live: state.listening, action: state.toggleListening)
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel("RUN TIME")
                    Text(timecode(state.elapsed))
                        .font(.system(size: 34, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(state.listening ? Skin.text : Skin.dim)
                    Button(action: state.reset) {
                        Text("BACK TO TOP").font(Skin.label).kerning(1).foregroundStyle(Skin.dim)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SectionLabel("MIC")
                    Text(state.micName.uppercased())
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Skin.dim)
                        .lineLimit(1)
                }
                LevelMeter(level: state.level)
                Text(state.heard.isEmpty ? " " : "…" + state.heard)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Skin.faint)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Text(state.status)
                .font(.system(size: 12))
                .foregroundStyle(Skin.dim)
                .fixedSize(horizontal: false, vertical: true)

            Rectangle().fill(Skin.edge).frame(height: 1)

            VStack(alignment: .leading, spacing: 12) {
                GearSlider(label: "TEXT SIZE", value: $state.fontSize, range: 32...180,
                           readout: "\(Int(state.fontSize))")
                GearSlider(label: "LINE WIDTH", value: $state.lineWidth, range: 0.3...0.86,
                           readout: "\(Int(state.lineWidth * 100))%")
                GearSlider(label: "READING LINE", value: $state.marker, range: 0.12...0.75,
                           readout: "\(Int(state.marker * 100))%")
                HStack(spacing: 10) {
                    Text("ALIGN").font(Skin.label).kerning(1).foregroundStyle(Skin.dim)
                    ForEach([("LEFT", "left"), ("CENTER", "center"), ("RIGHT", "right")], id: \.1) { item in
                        GearToggle(title: item.0, on: Binding(
                            get: { state.align == item.1 },
                            set: { if $0 { state.align = item.1 } }))
                    }
                    Spacer()
                }
                HStack(spacing: 10) {
                    GearToggle(title: "MIRROR", on: $state.mirror)
                    if state.glassFilled {
                        GearButton(title: "GLASS TO WINDOW") { AppDelegate.shared?.glassToWindow() }
                    } else {
                        GearButton(title: "SEND TO GLASS") { AppDelegate.shared?.placePrompter() }
                    }
                    Spacer()
                }
            }

            Rectangle().fill(Skin.edge).frame(height: 1)

            takes
        }
        .padding(16)
        .background(Skin.panel)
    }

    private var takes: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel("TAKES")
                Spacer()
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Skin.dim)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Skin.well)
                    Rectangle().fill(Skin.gold).frame(width: geo.size.width * progress)
                }
            }
            .frame(height: 3)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(state.script.beats) { beat in
                            takeRow(beat).id(beat.id)
                        }
                    }
                }
                .onChange(of: state.currentBeat) { _, beat in
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(beat, anchor: .center) }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("SPACE / ↓ / PG DN  next line    ↑ / PG UP  back a line")
                Text("← →  one word    1–9  jump to take    [ ]  prev / next")
                Text("P  on air    M  mirror    U  undo a voice jump")
            }
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .foregroundStyle(Skin.faint)
        }
    }

    private var progress: CGFloat {
        let total = state.script.spoken.count
        return total == 0 ? 0 : CGFloat(state.pos) / CGFloat(total)
    }

    private func takeRow(_ beat: Beat) -> some View {
        let current = beat.id == state.currentBeat
        let done = beat.firstSpoken < state.pos && !current
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(String(format: "%02d", beat.id + 1))
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(current ? Skin.gold : Skin.faint)
                .frame(width: 22, alignment: .leading)
            Text(beat.preview)
                .font(.system(size: 12.5))
                .lineLimit(1)
                .foregroundStyle(current ? Skin.text : (done ? Skin.faint : Skin.dim))
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(current ? Skin.gold.opacity(0.10) : Color.clear)
        .overlay(alignment: .leading) {
            Rectangle().fill(current ? Skin.gold : Color.clear).frame(width: 2)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            NSApp.keyWindow?.makeFirstResponder(nil)
            state.jump(toBeat: beat.id)
        }
    }

    private func timecode(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
    }
}

// MARK: - Gear-style components

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Skin.label).kerning(1.5).foregroundStyle(Skin.faint)
    }
}

/// Big round tally light: dark when idle, glowing red when listening.
private struct TallyButton: View {
    let live: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !live)) { timeline in
                light(pulse: (sin(timeline.date.timeIntervalSinceReferenceDate * 2.8) + 1) / 2)
            }
            .frame(width: 88, height: 88)
        }
        .buttonStyle(.plain)
        .help(live ? "Stop listening (P)" : "Start listening (P)")
    }

    private func light(pulse: Double) -> some View {
            ZStack {
                Circle()
                    .fill(Skin.well)
                    .overlay(Circle().stroke(Color(white: 1, opacity: 0.12), lineWidth: 1))
                Circle()
                    .fill(live
                          ? RadialGradient(colors: [Color(red: 1, green: 0.45, blue: 0.4), Skin.tally, Skin.tally.opacity(0.85)],
                                           center: .init(x: 0.4, y: 0.35), startRadius: 1, endRadius: 40)
                          : RadialGradient(colors: [Color(red: 0.32, green: 0.08, blue: 0.07), Color(red: 0.16, green: 0.04, blue: 0.04)],
                                           center: .init(x: 0.4, y: 0.35), startRadius: 1, endRadius: 40))
                    .padding(7)
                    .shadow(color: live ? Skin.tally.opacity(0.5 + 0.4 * pulse) : .clear, radius: live ? 18 : 0)
                Text(live ? "ON AIR" : "GO")
                    .font(.system(size: live ? 11 : 14, weight: .heavy).width(.expanded))
                    .kerning(1)
                    .foregroundStyle(live ? .white : Color(white: 0.75))
            }
    }
}

/// Segmented LED meter, green → amber → red.
private struct LevelMeter: View {
    let level: Float
    private let count = 28

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                let lit = Float(i) / Float(count) < level
                Rectangle()
                    .fill(color(i).opacity(lit ? 1 : 0.13))
                    .frame(height: 10)
            }
        }
    }

    private func color(_ i: Int) -> Color {
        let f = Double(i) / Double(count)
        if f > 0.86 { return Skin.tally }
        if f > 0.68 { return Color(red: 1, green: 0.72, blue: 0.1) }
        return Color(red: 0.2, green: 0.85, blue: 0.4)
    }
}

private struct GearButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Skin.label)
                .kerning(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Skin.well)
                .overlay(Rectangle().stroke(Color(white: 1, opacity: 0.14)))
        }
        .buttonStyle(.plain)
    }
}

private struct GearToggle: View {
    let title: String
    @Binding var on: Bool
    var body: some View {
        Button { on.toggle() } label: {
            HStack(spacing: 6) {
                Circle().fill(on ? Skin.gold : Skin.faint.opacity(0.5)).frame(width: 7, height: 7)
                    .shadow(color: on ? Skin.gold : .clear, radius: 4)
                Text(title).font(Skin.label).kerning(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Skin.well)
            .overlay(Rectangle().stroke(on ? Skin.gold.opacity(0.5) : Color(white: 1, opacity: 0.14)))
        }
        .buttonStyle(.plain)
    }
}

private struct GearSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let readout: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                SectionLabel(label)
                Spacer()
                Text(readout)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Skin.dim)
            }
            Slider(value: $value, in: range)
                .controlSize(.small)
        }
    }
}
