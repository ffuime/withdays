import KanaKanjiConverterModule
import SwiftUI

/// The theme's colors.
struct FuliccPalette {
    let background: Color
    let key: Color
    let side: Color
    let pressed: Color
    let text: Color
    let accent: Color

    init(dark: Bool) {
        func hex(_ value: Int) -> Color {
            Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
        }
        if dark {
            background = hex(0x1C1C1E); key = hex(0x3A3A3D); side = hex(0x2A2A2D); pressed = hex(0x55555A)
            text = .white; accent = hex(0x4C9AFF)
        } else {
            background = hex(0xE3E5E9); key = .white; side = hex(0xCDD0D7); pressed = hex(0xB4B8C0)
            text = .black; accent = hex(0x2F7CF6)
        }
    }
}

extension FuliccState {
    var palette: FuliccPalette { FuliccPalette(dark: dark) }
}

/// The candidate bar on top, the board below.
struct FuliccRootView: View {
    @Environment(FuliccState.self) private var state

    var body: some View {
        let palette = state.palette
        VStack(spacing: 0) {
            Group {
                if state.panel != nil || state.emojiSearching {
                    FuliccPanelBar()
                } else {
                    FuliccCandidateBar()
                }
            }
            .frame(height: FuliccSettings.barHeight)
            ZStack {
                if state.panel != nil {
                    FuliccPanel()
                        .transition(.opacity)
                } else {
                    FuliccBoard()
                        .transition(.opacity)
                }
                if state.showAllCandidates {
                    FuliccAllCandidates()
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .frame(height: state.settings.boardHeight)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(palette.background)
        .foregroundStyle(palette.text)
        .environment(\.colorScheme, state.dark ? .dark : .light)
    }
}

// MARK: - Candidate bar

/// Typing: the candidates, and ⌄ for all of them. Otherwise: 定型文 on the left, a strip to drag the cursor along
/// in the middle, and ✕ to close the keyboard on the right. After ⌫'s flick, 取り消し.
struct FuliccCandidateBar: View {
    @Environment(FuliccState.self) private var state
    @State private var moved = 0

    var body: some View {
        Group {
            if state.isComposing {
                composing
            } else if state.undoText != nil {
                undo
            } else if !state.predictions.isEmpty {
                predictions
            } else {
                idle
            }
        }
        .padding(.horizontal, 6)
        .animation(.snappy(duration: 0.22), value: state.isComposing)
    }

    /// After a commit: what may come next, sideways only, with ✕ to go back to the usual bar.
    private var predictions: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(state.predictions.enumerated()), id: \.offset) { _, prediction in
                        Button { state.commitPrediction(prediction) } label: {
                            Text(prediction.text)
                                .font(.system(size: 18))
                                .lineLimit(1)
                                .padding(.horizontal, 11)
                                .frame(maxHeight: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            FuliccBarButton(symbol: "xmark", label: "予測を閉じる") { state.dismissPredictions() }
        }
        .transition(.opacity)
    }

    private var idle: some View {
        HStack(spacing: 0) {
            FuliccBarButton(symbol: "text.bubble", label: "定型文") { state.togglePanel(.phrases) }
            cursorStrip
            FuliccBarButton(symbol: "keyboard.chevron.compact.down", label: "キーボードを閉じる") { state.dismiss() }
        }
    }

    /// Drag sideways to move the cursor.
    private var cursorStrip: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.left")
            Image(systemName: "character.cursor.ibeam")
            Image(systemName: "chevron.right")
        }
        .font(.system(size: 13, weight: .semibold))
        .opacity(0.28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    let steps = Int(value.translation.width / 11)
                    if steps != moved {
                        state.moveCursor(steps - moved)
                        moved = steps
                    }
                }
                .onEnded { _ in moved = 0 }
        )
        .accessibilityElement()
        .accessibilityLabel("カーソル移動")
        .accessibilityAdjustableAction { direction in
            state.moveCursor(direction == .increment ? 1 : -1)
        }
    }

    private var undo: some View {
        HStack {
            Button { state.undoDelete() } label: {
                Label("取り消し", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
            Spacer()
            FuliccBarButton(symbol: "xmark", label: "取り消さない") { state.dropUndo() }
        }
        .transition(.opacity)
    }

    @ViewBuilder
    private var composing: some View {
        HStack(spacing: 4) {
            if !state.hasFullAccess {
                notice("フルアクセスをオンにすると変換できます")
            } else if !state.dictionaryReady {
                notice("辞書を QYOBI の Fulicc でダウンロードしてください")
            } else {
                candidates
            }
            if state.candidates.count > 1 {
                FuliccBarButton(symbol: state.showAllCandidates ? "chevron.up" : "chevron.down", label: "すべての候補") {
                    withAnimation(.snappy(duration: 0.28)) { state.showAllCandidates.toggle() }
                }
            }
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .opacity(0.6)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
    }

    private var candidates: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(state.corrections.enumerated()), id: \.offset) { _, candidate in
                        Button { state.commitCorrection(candidate) } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "wand.and.sparkles")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(state.palette.accent)
                                Text(candidate.text)
                                    .font(.system(size: 18))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("訂正候補 " + candidate.text)
                        .transition(.opacity)
                    }
                    ForEach(Array(state.candidates.prefix(40).enumerated()), id: \.offset) { index, candidate in
                        Button { state.commit(candidate) } label: {
                            Text(candidate.text)
                                .font(.system(size: 18))
                                .lineLimit(1)
                                .padding(.horizontal, 11)
                                .frame(maxHeight: .infinity)
                                .background {
                                    if state.selected == index {
                                        Capsule().fill(state.palette.key)
                                            .padding(.vertical, 6)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(index)
                    }
                }
            }
            .onChange(of: state.selected) { _, selected in
                if let selected { withAnimation(.snappy) { reader.scrollTo(selected, anchor: .center) } }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// A round glass button in the candidate bar.
struct FuliccBarButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 36, height: 36)
                .glassEffect(.regular.interactive(), in: .circle)
                .frame(width: 44, height: FuliccSettings.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Every candidate, over the board.
struct FuliccAllCandidates: View {
    @Environment(FuliccState.self) private var state

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) {
                ForEach(Array(state.candidates.enumerated()), id: \.offset) { _, candidate in
                    Button { state.commit(candidate) } label: {
                        Text(candidate.text)
                            .font(.system(size: 18))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(state.palette.key.opacity(0.7)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
        .background(state.palette.background.opacity(0.55))
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
    }
}

// MARK: - Board

/// クリップボード / 123 / あA / 絵文字 on the left, the 12 keys, ⌫ / 空白 / 改行 on the right.
struct FuliccBoard: View {
    @Environment(FuliccState.self) private var state

    private var rows: [[FuliccKey]] {
        switch state.mode {
        case .kana: FuliccLayout.kana
        case .alpha: FuliccLayout.alpha
        case .number: FuliccLayout.number
        }
    }

    var body: some View {
        let sp = FuliccSettings.spacing
        let h = state.settings.keyHeight
        GeometryReader { geo in
            let side = (geo.size.width - sp * 6) * 0.19
            HStack(alignment: .top, spacing: sp) {
                VStack(spacing: sp) {
                    FuliccSideKey(symbol: "doc.on.clipboard", label: "クリップボード") { state.togglePanel(.clipboard) }
                        .frame(height: h)
                    FuliccSideKey(text: state.mode == .number ? (state.textMode == .kana ? "あいう" : "ABC") : "123", label: "数字と記号") {
                        state.toggleNumber()
                    }
                    .frame(height: h)
                    FuliccSideKey(label: "かなと英字") { state.toggleKanaAlpha() } face: {
                        HStack(spacing: 1) {
                            Text("あ").foregroundStyle(state.textMode == .kana ? state.palette.accent : state.palette.text)
                            Text("A").foregroundStyle(state.textMode == .alpha ? state.palette.accent : state.palette.text)
                        }
                        .font(.system(size: 19, weight: .medium))
                    }
                    .frame(height: h)
                    if state.isComposing, state.mode == .kana {
                        FuliccSideKey(text: "カナ", label: "カタカナにする") { state.katakana() }
                            .frame(height: h)
                    } else {
                        FuliccSideKey(symbol: "face.smiling", label: "絵文字") { state.togglePanel(.emoji) }
                            .frame(height: h)
                    }
                }
                .frame(width: side)

                VStack(spacing: sp) {
                    ForEach(rows.indices, id: \.self) { index in
                        HStack(spacing: sp) {
                            ForEach(rows[index]) { key in
                                FuliccFlickKey(key: key)
                            }
                        }
                        .frame(height: h)
                        .zIndex(rows[index].contains(where: { $0.id == state.activeKey }) ? 10 : 0)
                    }
                }
                .zIndex(1)

                VStack(spacing: sp) {
                    FuliccDeleteKey().frame(height: h)
                    FuliccSpaceKey().frame(height: h)
                    FuliccReturnKey().frame(height: h * 2 + sp)
                }
                .frame(width: side)
            }
            .padding(sp)
        }
    }
}

/// A key's face: a rounded fill that dips a little while pressed.
struct FuliccKeyFace<Content: View>: View {
    var side = false
    var accent = false
    var pressed = false
    @ViewBuilder var content: Content

    @Environment(FuliccState.self) private var state

    var body: some View {
        let palette = state.palette
        let fill = accent ? palette.accent : pressed ? palette.pressed : side ? palette.side : palette.key
        content
            .foregroundStyle(accent ? Color.white : palette.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill))
            .scaleEffect(pressed ? 0.96 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: pressed)
            .contentShape(Rectangle())
    }
}

struct FuliccKeyButtonStyle: ButtonStyle {
    var side = true
    var accent = false

    func makeBody(configuration: Configuration) -> some View {
        FuliccKeyFace(side: side, accent: accent, pressed: configuration.isPressed) {
            configuration.label
        }
    }
}

/// A key on the left column.
struct FuliccSideKey<Face: View>: View {
    let label: String
    let action: () -> Void
    @ViewBuilder var face: Face

    var body: some View {
        Button(action: action) { face }
            .buttonStyle(FuliccKeyButtonStyle())
            .accessibilityLabel(label)
    }
}

extension FuliccSideKey where Face == AnyView {
    init(symbol: String, label: String, action: @escaping () -> Void) {
        self.init(label: label, action: action) {
            AnyView(Image(systemName: symbol).font(.system(size: 20, weight: .regular)))
        }
    }

    init(text: String, label: String, action: @escaping () -> Void) {
        self.init(label: label, action: action) {
            AnyView(Text(text).font(.system(size: 18, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6))
        }
    }
}

/// A 12-key key: tap, or flick in four directions; the flick's character shows in a glass cross around the key.
struct FuliccFlickKey: View {
    let key: FuliccKey

    @Environment(FuliccState.self) private var state
    @State private var pressed = false
    @State private var direction = FlickDirection.center

    var body: some View {
        FuliccKeyFace(side: key.modifier, pressed: pressed) {
            Text(key.label)
                .font(.system(size: key.label.count > 2 ? 17 : 25, weight: .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .overlay {
            if pressed, direction != .center, key.hasFlicks {
                FuliccFlickGuide(key: key, direction: direction)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.14), value: direction)
        .zIndex(pressed ? 10 : 0)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !pressed {
                        pressed = true
                        state.activeKey = key.id
                    }
                    let next = Self.direction(value.translation, threshold: state.settings.flickThreshold)
                    if next != direction {
                        direction = next
                        if next != .center, key.output(next) != nil { state.selectionFeedback() }
                    }
                }
                .onEnded { value in
                    let final = Self.direction(value.translation, threshold: state.settings.flickThreshold)
                    pressed = false
                    direction = .center
                    state.activeKey = nil
                    state.flick(key, final)
                }
        )
        .accessibilityElement()
        .accessibilityLabel(key.label)
        .accessibilityAddTraits(.isKeyboardKey)
        .accessibilityAction { state.flick(key, .center) }
    }

    static func direction(_ translation: CGSize, threshold: CGFloat) -> FlickDirection {
        let dx = translation.width
        let dy = translation.height
        guard max(abs(dx), abs(dy)) >= threshold else { return .center }
        if abs(dx) > abs(dy) { return dx < 0 ? .left : .right }
        return dy < 0 ? .up : .down
    }
}

/// The key's five characters as a cross of glass cells, the chosen one lit.
struct FuliccFlickGuide: View {
    let key: FuliccKey
    let direction: FlickDirection

    @Environment(FuliccState.self) private var state

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            GlassEffectContainer(spacing: 4) {
                ZStack {
                    ForEach(FlickDirection.allCases, id: \.self) { dir in
                        if let output = key.output(dir) {
                            cell(output.label, chosen: dir == direction)
                                .frame(width: w, height: h)
                                .offset(x: dir == .left ? -w : dir == .right ? w : 0,
                                        y: dir == .up ? -h : dir == .down ? h : 0)
                        }
                    }
                }
                .frame(width: w, height: h)
            }
        }
        .allowsHitTesting(false)
    }

    private func cell(_ text: String, chosen: Bool) -> some View {
        let palette = state.palette
        return Text(text)
            .font(.system(size: chosen ? 27 : 21, weight: chosen ? .semibold : .regular))
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .foregroundStyle(chosen ? Color.white : palette.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassEffect(chosen ? .regular.tint(palette.accent) : .regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .scaleEffect(chosen ? 1.06 : 1)
    }
}

/// ⌫: one character, held to repeat, flicked left for everything before the cursor.
struct FuliccDeleteKey: View {
    @Environment(FuliccState.self) private var state
    @State private var pressed = false
    @State private var repeating = false
    @State private var swiped = false
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        FuliccKeyFace(side: true, pressed: pressed) {
            Image(systemName: swiped ? "delete.backward.fill" : "delete.backward")
                .font(.system(size: 21))
                .symbolEffect(.bounce, value: swiped)
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !pressed {
                        pressed = true
                        state.feedback()
                        repeatTask = Task {
                            try? await Task.sleep(for: .seconds(0.4))
                            while !Task.isCancelled {
                                repeating = true
                                state.backspace()
                                try? await Task.sleep(for: .milliseconds(70))
                            }
                        }
                    }
                    let dx = value.translation.width
                    if !repeating, dx < -max(state.settings.flickThreshold, 24) {
                        if !swiped { swiped = true; state.selectionFeedback() }
                        repeatTask?.cancel()
                    } else if swiped, dx > -12 {
                        swiped = false
                    }
                }
                .onEnded { _ in
                    repeatTask?.cancel()
                    if swiped {
                        state.deleteToStart()
                    } else if !repeating {
                        state.backspace()
                    }
                    pressed = false
                    repeating = false
                    swiped = false
                }
        )
        .accessibilityElement()
        .accessibilityLabel("削除")
        .accessibilityAddTraits(.isKeyboardKey)
        .accessibilityAction { state.backspace() }
    }
}

/// 空白: half width, flicked left for full width. While composing, 次候補.
struct FuliccSpaceKey: View {
    @Environment(FuliccState.self) private var state
    @State private var pressed = false
    @State private var swiped = false

    var body: some View {
        let next = state.isComposing && state.mode == .kana && !state.candidates.isEmpty
        FuliccKeyFace(side: true, pressed: pressed) {
            Text(next ? "次候補" : swiped ? "全角" : "空白")
                .font(.system(size: 17, weight: .medium))
                .contentTransition(.opacity)
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    pressed = true
                    let left = value.translation.width < -max(state.settings.flickThreshold, 20)
                    if left != swiped {
                        swiped = left
                        if left { state.selectionFeedback() }
                    }
                }
                .onEnded { _ in
                    state.space(fullWidth: swiped)
                    pressed = false
                    swiped = false
                }
        )
        .accessibilityElement()
        .accessibilityLabel(next ? "次候補" : "空白")
        .accessibilityAddTraits(.isKeyboardKey)
        .accessibilityAction { state.space(fullWidth: false) }
    }
}

/// 改行 / 確定, or what the field asks for (検索, 送信…).
struct FuliccReturnKey: View {
    @Environment(FuliccState.self) private var state

    var body: some View {
        let label = state.isComposing ? "確定" : state.returnLabel
        Button { state.returnKey() } label: {
            Text(label)
                .font(.system(size: 17, weight: .semibold))
                .contentTransition(.opacity)
        }
        .buttonStyle(FuliccKeyButtonStyle(accent: label != "改行" && label != "確定"))
        .accessibilityLabel(label)
    }
}
