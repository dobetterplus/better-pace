import SwiftUI

/// The DoBetter Mac app look (locked 12/11/2026): ~/Projects/DoBetter Site/brand/mac-app-DESIGN.md.
/// Light or dark follows the system. Better Pace has no screens to switch between, so the strong blue
/// gradient from the spec's rail runs behind the right-hand controls column instead of a nav rail.
enum Rail {
    static let text = Color(hex: 0xF1F7FF)
    static let soft = Color(hex: 0xB9DCFF)
    static let muted = Color(hex: 0xB9DCFF).opacity(0.72)
    static let hair = Color.white.opacity(0.16)
    static let chip = Color.white.opacity(0.10)
}

struct ControlView: View {
    @ObservedObject var state: AppState
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            topBar
            HStack(spacing: 0) {
                editor
                    .frame(minWidth: 360, maxWidth: .infinity)
                sidebar
                    .frame(width: 350)
                    .background(Theme.rail(dark: scheme == .dark))
            }
        }
        .background(Theme.canvas)
        .ignoresSafeArea(.container, edges: .top)
        .foregroundStyle(Theme.ink)
        .tint(Theme.focus)
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 7) {
            Text("+").font(Theme.font(20, .bold)).foregroundStyle(Theme.gold)
            Text("Better").font(Theme.font(16, .semibold)).foregroundStyle(Theme.titleDo)
            Text("Pace").font(Theme.font(16, .semibold)).foregroundStyle(Theme.titleBetter).padding(.leading, -2)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(Theme.bar)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.barLine).frame(height: 1) }
        .overlay(alignment: .topLeading) {
            if Theme.drawFakeLights {
                HStack(spacing: 8) {
                    Circle().fill(Color(hex: 0xFF5F69)); Circle().fill(Theme.gold); Circle().fill(Color(hex: 0x31CD65))
                }
                .frame(width: 52, height: 12).padding(.leading, 18).padding(.top, 20)
            }
        }
    }

    // MARK: - Script editor

    private var editor: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SectionLabel("SCRIPT")
                Text(state.fileURL?.deletingPathExtension().lastPathComponent ?? (state.text.isEmpty ? "No script open" : "Untitled"))
                    .font(Theme.font(12, .medium)).foregroundStyle(Theme.inkSoft).lineLimit(1)
                if state.edited {
                    Text("EDITED").font(Theme.font(10, .semibold)).tracking(1)
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(Theme.tint).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                Spacer(minLength: 8)
                Button("New", action: state.newScript).buttonStyle(QuietButtonStyle())
                Button("Paste") { state.pasteFromClipboard() }.buttonStyle(QuietButtonStyle())
                Button("Open", action: state.showOpenPanel).buttonStyle(QuietButtonStyle())
                Button("Save", action: state.save).buttonStyle(QuietButtonStyle()).disabled(!state.edited)
                DoBetterLogo(height: 18).padding(.leading, 8)
            }
            ScriptEditor(text: $state.text, state: state)
                .background(Theme.surface)
                .card()
                .overlay {
                    if state.text.isEmpty {
                        Text("Paste your script here (Cmd+V), drop a file on this window, or press Open.")
                            .font(Theme.font(13)).foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.center).padding(30).allowsHitTesting(false)
                    }
                }
            Text("Blank line = new take  ·  [brackets] = note to yourself, never waited on  ·  Esc leaves the editor")
                .font(Theme.font(11))
                .foregroundStyle(Theme.muted)
        }
        .padding(22)
    }

    // MARK: - Controls column (on the rail gradient)

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 18) {
                TallyButton(live: state.listening, action: state.toggleListening)
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel("RUN TIME", onRail: true)
                    Text(timecode(state.elapsed))
                        .font(Theme.font(30, .medium))
                        .monospacedDigit()
                        .foregroundStyle(state.listening ? Rail.text : Rail.soft)
                    Button(action: state.reset) {
                        Text("BACK TO TOP").font(Theme.font(10, .semibold)).tracking(1.1).foregroundStyle(Rail.soft)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SectionLabel("MIC", onRail: true)
                    Text(state.micName.uppercased())
                        .font(Theme.font(10, .medium))
                        .foregroundStyle(Rail.muted)
                        .lineLimit(1)
                }
                LevelMeter(level: state.level)
                Text(state.heard.isEmpty ? " " : "…" + state.heard)
                    .font(Theme.font(11))
                    .foregroundStyle(Rail.muted)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Text(state.status)
                .font(Theme.font(12))
                .foregroundStyle(Rail.soft)
                .fixedSize(horizontal: false, vertical: true)

            Rectangle().fill(Rail.hair).frame(height: 1)

            VStack(alignment: .leading, spacing: 12) {
                GearSlider(label: "TEXT SIZE", value: $state.fontSize, range: 32...180,
                           readout: "\(Int(state.fontSize))")
                GearSlider(label: "LINE WIDTH", value: $state.lineWidth, range: 0.3...0.86,
                           readout: "\(Int(state.lineWidth * 100))%")
                GearSlider(label: "READING LINE", value: $state.marker, range: 0.12...0.75,
                           readout: "\(Int(state.marker * 100))%")
                HStack(spacing: 8) {
                    SectionLabel("ALIGN", onRail: true)
                    ForEach([("LEFT", "left"), ("CENTER", "center"), ("RIGHT", "right")], id: \.1) { item in
                        GearToggle(title: item.0, on: Binding(
                            get: { state.align == item.1 },
                            set: { if $0 { state.align = item.1 } }))
                    }
                    Spacer()
                }
                HStack(spacing: 8) {
                    GearToggle(title: "MIRROR", on: $state.mirror)
                    if state.glassFilled {
                        GearButton(title: "GLASS TO WINDOW") { AppDelegate.shared?.glassToWindow() }
                    } else {
                        GearButton(title: "SEND TO GLASS") { AppDelegate.shared?.placePrompter() }
                    }
                    Spacer()
                }
            }

            Rectangle().fill(Rail.hair).frame(height: 1)

            takes
        }
        .padding(18)
        .tint(Rail.text)
        .foregroundStyle(Rail.text)
    }

    private var takes: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel("TAKES", onRail: true)
                Spacer()
                Text("\(Int(progress * 100))%")
                    .font(Theme.font(11, .semibold))
                    .foregroundStyle(Rail.soft)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.black.opacity(0.28))
                    Capsule().fill(Theme.gold).frame(width: geo.size.width * progress)
                }
            }
            .frame(height: 4)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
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
            .font(Theme.font(9, .medium))
            .foregroundStyle(Rail.muted)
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
                .font(Theme.font(12, .bold)).monospacedDigit()
                .foregroundStyle(current ? Theme.blue : Rail.soft.opacity(0.7))
                .frame(width: 22, alignment: .leading)
            Text(beat.preview)
                .font(Theme.font(12, current ? .semibold : .regular))
                .lineLimit(1)
                .foregroundStyle(current ? Theme.navy : (done ? Rail.muted.opacity(0.7) : Rail.text))
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 9)
        .background(current ? Color.white : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(color: current ? Color(hex: 0x001D44).opacity(0.15) : .clear, radius: 3, y: 2)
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

// MARK: - Components

private struct SectionLabel: View {
    let text: String
    var onRail = false
    init(_ text: String, onRail: Bool = false) { self.text = text; self.onRail = onRail }
    var body: some View {
        Text(text).font(Theme.font(11, .semibold)).tracking(1.1)
            .foregroundStyle(onRail ? Rail.soft : Theme.muted)
    }
}

/// The GO button: the spec's primary button as a round key (navy fill, hairline edge, gold accent).
/// Red only while live, because red there is a function color.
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
                .fill(live ? Theme.stop : Theme.navy)
                .overlay(Circle().strokeBorder(live ? Color.white.opacity(0.5) : Color(hex: 0x9CCBF7).opacity(0.55), lineWidth: 1.5))
                .shadow(color: live ? Theme.stop.opacity(0.45 + 0.4 * pulse) : Color.black.opacity(0.35),
                        radius: live ? 16 : 3, y: live ? 0 : 2)
            VStack(spacing: 3) {
                Text(live ? "ON AIR" : "GO")
                    .font(Theme.font(live ? 12 : 22, .bold)).tracking(live ? 1 : 1.5)
                    .foregroundStyle(.white)
                if !live { RoundedRectangle(cornerRadius: 1.5).fill(Theme.gold).frame(width: 18, height: 3) }
            }
        }
        .frame(width: 80, height: 80)
    }
}

/// Segmented level meter: light blue, gold near the top, red only at the clip end.
private struct LevelMeter: View {
    let level: Float
    private let count = 28

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                let lit = Float(i) / Float(count) < level
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(lit ? color(i) : Color.black.opacity(0.28))
                    .frame(height: 10)
            }
        }
    }

    private func color(_ i: Int) -> Color {
        let f = Double(i) / Double(count)
        if f > 0.86 { return Theme.stop }
        if f > 0.68 { return Theme.gold }
        return Color(hex: 0xB9DCFF)
    }
}

private struct GearButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.font(10, .semibold)).tracking(1)
                .foregroundStyle(Rail.text)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(Rail.chip)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// On = white pill with navy text (the spec's selected item); off = a faint chip.
private struct GearToggle: View {
    let title: String
    @Binding var on: Bool
    var body: some View {
        Button { on.toggle() } label: {
            Text(title)
                .font(Theme.font(10, .semibold)).tracking(1)
                .foregroundStyle(on ? Theme.navy : Rail.text)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(on ? Color.white : Rail.chip)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(on ? Color.clear : Color.white.opacity(0.28), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                SectionLabel(label, onRail: true)
                Spacer()
                Text(readout)
                    .font(Theme.font(11, .semibold)).monospacedDigit()
                    .foregroundStyle(Rail.text)
            }
            Slider(value: $value, in: range)
                .controlSize(.small)
        }
    }
}
