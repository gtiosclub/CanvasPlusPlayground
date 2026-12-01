//
//  AgentOrbView.swift
//  CanvasPlusPlayground
//

import SwiftData
import SwiftUI

/// The floating assistant, resting along the bottom of the window (bottom-left at first).
///
/// - Hover (Mac) or long press (iPhone): question chips spring out above the orb. On iPhone,
///   keep holding and slide onto a chip, then let go to ask it, like a context menu.
/// - Click or tap: a text field and mic slide out next to it.
/// - Asking: a mini chat card opens from the orb's side.
/// - Drag: the orb follows the finger and, when let go, falls back to the bottom. It remembers
///   where it was left.
@available(iOS 26.0, macOS 26.0, *)
struct AgentOrbOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass

    @Bindable var model: AssistantModel
    @State private var hoverEndTask: Task<Void, Never>?
    @FocusState private var isFieldFocused: Bool

    /// Where each chip sits, so a press that started on the orb can land on one.
    @State private var chipFrames: [AssistantSuggestion.ID: CGRect] = [:]
    /// The chip under the finger while pressing and sliding.
    @State private var pressedChip: AssistantSuggestion.ID?
    /// Whether this press is the one that opened the chips.
    @State private var pressOpenedChips = false
    @State private var isPressing = false

    /// Where the orb was left, as a fraction of the bottom edge (0 = left, where it starts).
    @AppStorage("assistant.orbRestingX") private var orbFraction: Double = 0
    /// How far the orb is from its resting spot while dragged or falling.
    @State private var dragX: CGFloat = 0
    @State private var dragY: CGFloat = 0
    @State private var isDragging = false
    @State private var isSquashed = false
    @State private var landings = 0

    static let orbSize: CGFloat = 52
    private static let space = "assistantOverlay"
    private var radius: CGFloat { Self.orbSize / 2 }

    /// Where things go for the current window size.
    private struct Layout {
        let size: CGSize
        let restX: CGFloat
        let restY: CGFloat
        let onRight: Bool
        let inputBeside: Bool
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = layout(for: proxy)

            VStack(alignment: layout.onRight ? .trailing : .leading, spacing: 12) {
                if model.mode == .chat {
                    AssistantChatCard(model: model)
                        .environment(model)
                        .frame(width: cardWidth)
                        .frame(maxHeight: 560)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.2, anchor: layout.onRight ? .bottomTrailing : .bottomLeading).combined(with: .opacity),
                            removal: .scale(scale: 0.6, anchor: layout.onRight ? .bottomTrailing : .bottomLeading).combined(with: .opacity)
                        ))
                }

                if model.mode == .suggestions {
                    SuggestionStack(suggestions: model.suggestions, highlighted: pressedChip, coordinateSpace: Self.space, alignment: layout.onRight ? .trailing : .leading) { suggestion in
                        model.ask(suggestion.text)
                    }
                    .onPreferenceChange(ChipFramesKey.self) { chipFrames = $0 }
                    #if os(macOS)
                    .onHover(perform: hoverChanged)
                    #endif
                    .transition(.opacity)
                }

                if model.mode == .input && !layout.inputBeside {
                    inputBar(anchor: layout.onRight ? .bottomTrailing : .bottomLeading)
                }

                if model.mode != .chat {
                    orbRow(layout)
                }
            }
            .padding(.horizontal, OrbPlacement.margin)
            .padding(.bottom, bottomPadding)
            .frame(width: layout.size.width, height: layout.size.height, alignment: layout.onRight ? .bottomTrailing : .bottomLeading)
        }
        .coordinateSpace(.named(Self.space))
        .onChange(of: model.mode) { _, mode in
            isFieldFocused = mode == .input
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.66), value: model.mode)
    }

    private func layout(for proxy: GeometryProxy) -> Layout {
        let size = proxy.size
        let restY = size.height - bottomPadding - radius
        let restX = OrbPlacement.x(forFraction: orbFraction, width: size.width, radius: radius)
        let onRight = restX >= size.width / 2
        // The text field slides out beside the orb when there's room, otherwise above it.
        let room = onRight
            ? restX - radius - 10 - OrbPlacement.margin
            : size.width - OrbPlacement.margin - (restX + radius + 10)
        return Layout(size: size, restX: restX, restY: restY, onRight: onRight, inputBeside: room >= inputWidth)
    }

    // MARK: Orb row

    /// A full-width row along the bottom; the orb sits at its resting x inside it.
    private func orbRow(_ layout: Layout) -> some View {
        let rowWidth = max(layout.size.width - OrbPlacement.margin * 2, Self.orbSize)
        let orbLeading = layout.restX - OrbPlacement.margin - radius

        return ZStack(alignment: .leading) {
            if model.mode == .input && layout.inputBeside {
                inputBar(anchor: layout.onRight ? .trailing : .leading)
                    .offset(x: layout.onRight ? orbLeading - 10 - inputWidth : orbLeading + Self.orbSize + 10)
            }

            orb(layout)
                .offset(x: orbLeading)
                .animation(.spring(response: 0.5, dampingFraction: 0.72), value: layout.restX)
                .offset(x: dragX)
                .offset(y: dragY)
        }
        .frame(width: rowWidth, height: Self.orbSize, alignment: .leading)
    }

    private func inputBar(anchor: UnitPoint) -> some View {
        AssistantInputBar(model: model, isFocused: $isFieldFocused)
            .frame(width: inputWidth)
            .transition(.scale(scale: 0.15, anchor: anchor).combined(with: .opacity))
    }

    private func orb(_ layout: Layout) -> some View {
        AgentOrb(isActive: model.mode != .idle || model.isSpotlightPresented || isDragging, isListening: model.voice.isListening)
            .overlay(alignment: .topTrailing) {
                if model.hasConversation && model.mode == .idle {
                    Circle()
                        .fill(.blue)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityLabel("Conversation in progress")
                }
            }
            .scaleEffect(isDragging ? 1.12 : 1)
            .scaleEffect(x: isSquashed ? 1.16 : 1, y: isSquashed ? 0.84 : 1, anchor: .bottom)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isDragging)
            // Long press wins over taps, and a double tap wins over a single one, so
            // holding never opens the text field and a double tap never opens it twice.
            .gesture(
                LongPressGesture(minimumDuration: 0.35)
                    .exclusively(before: TapGesture(count: 2).exclusively(before: TapGesture()))
                    .onEnded { value in
                        switch value {
                        case .first:
                            holdRecognized()
                        case .second(.first):
                            model.toggleSpotlight()
                        case .second(.second):
                            model.isSpotlightPresented ? model.toggleSpotlight() : model.tapOrb()
                        }
                    }
            )
            #if os(iOS)
            .sensoryFeedback(.impact(weight: .light), trigger: model.mode)
            .sensoryFeedback(.selection, trigger: pressedChip) { _, new in new != nil }
            .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.7), trigger: landings)
            #endif
            // Runs alongside the press. After a hold has opened the chips it follows the finger
            // so sliding onto a chip and letting go asks it; moving straight away drags the orb.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        if isPressing {
                            fingerMoved(to: value.location)
                        } else {
                            dragChanged(value, layout: layout)
                        }
                    }
                    .onEnded { value in
                        if isPressing {
                            fingerLifted()
                        } else {
                            dragEnded(value, layout: layout)
                        }
                    }
            )
            #if os(macOS)
            .onHover(perform: hoverChanged)
            #endif
            .accessibilityLabel("Assistant")
            .accessibilityHint("Tap to ask a question. Double tap to search everything. Touch and hold for suggestions. Drag to move.")
            .accessibilityAction(named: "Search Everything") { model.toggleSpotlight() }
            .accessibilityAddTraits(.isButton)
            .transition(.scale.combined(with: .opacity))
    }

    // MARK: Drag and fall

    private func dragChanged(_ value: DragGesture.Value, layout: Layout) {
        guard !model.isSpotlightPresented, model.mode == .idle || isDragging else { return }

        if !isDragging {
            // A short wobble is still a tap; past this the finger is moving the orb.
            guard hypot(value.translation.width, value.translation.height) > 10 else { return }
            isDragging = true
        }

        // Stay on screen; below the resting row only stretches a little.
        let minDX = radius - layout.restX
        let maxDX = layout.size.width - radius - layout.restX
        let minDY = radius - layout.restY
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            dragX = min(max(value.translation.width, minDX), maxDX)
            dragY = max(min(value.translation.height, 12), minDY)
        }
    }

    private func dragEnded(_ value: DragGesture.Value, layout: Layout) {
        guard isDragging else { return }
        isDragging = false

        // Keep a bit of the throw, then pick the spot it'll land on.
        let currentX = layout.restX + dragX
        let thrownX = OrbPlacement.clamp(currentX + value.velocity.width * 0.12, width: layout.size.width, radius: radius)
        let fraction = OrbPlacement.fraction(of: thrownX, width: layout.size.width, radius: radius)
        let landingX = thrownX

        // Re-base on the new resting spot so the orb doesn't jump.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            orbFraction = fraction
            dragX = currentX - landingX
        }

        guard !reduceMotion else {
            withAnimation(.easeInOut(duration: 0.25)) {
                dragX = 0
                dragY = 0
            }
            return
        }

        let fall = OrbPlacement.fallDuration(height: -dragY)
        withAnimation(.easeOut(duration: fall)) { dragX = 0 }
        // Gravity: slow at the top, fastest at the bottom.
        withAnimation(.timingCurve(0.55, 0, 1, 1, duration: fall)) {
            dragY = 0
        } completion: {
            land()
        }
    }

    /// A squash on impact, then a springy recovery.
    private func land() {
        landings += 1
        withAnimation(.spring(response: 0.14, dampingFraction: 0.7)) {
            isSquashed = true
        } completion: {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.42)) { isSquashed = false }
        }
    }

    // MARK: Press and slide

    /// The hold finished while the finger is still down.
    private func holdRecognized() {
        guard !model.isSpotlightPresented, !isDragging else { return }
        isPressing = true
        pressOpenedChips = model.mode != .suggestions
        model.showSuggestions()
    }

    private func fingerMoved(to location: CGPoint) {
        guard isPressing else { return }
        let hit = chipFrames.first { $0.value.insetBy(dx: -8, dy: -4).contains(location) }?.key
        if hit != pressedChip {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { pressedChip = hit }
        }
    }

    private func fingerLifted() {
        guard isPressing else { return }
        defer {
            isPressing = false
            pressOpenedChips = false
            pressedChip = nil
        }

        if let id = pressedChip, let suggestion = model.suggestions.first(where: { $0.id == id }) {
            model.ask(suggestion.text)
        } else if !pressOpenedChips {
            // Holding the orb again with the chips already open closes them, as before.
            model.hideSuggestions()
        }
        // Otherwise the chips stay open, to tap.
    }

    #if os(macOS)
    private func hoverChanged(_ inside: Bool) {
        hoverEndTask?.cancel()
        if inside {
            model.showSuggestions()
        } else {
            hoverEndTask = Task {
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                model.hideSuggestions()
            }
        }
    }
    #endif

    private var bottomPadding: CGFloat {
        sizeClass == .compact ? 64 : 20
    }

    private var cardWidth: CGFloat {
        #if os(macOS)
        380
        #else
        sizeClass == .compact ? 340 : 380
        #endif
    }

    private var inputWidth: CGFloat {
        sizeClass == .compact ? 260 : 320
    }
}

// MARK: - Orb

/// The agent icon in a glass circle, breathing gently, with a turning gradient ring when active.
@available(iOS 26.0, macOS 26.0, *)
struct AgentOrb: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var isActive: Bool
    var isListening = false
    var size: CGFloat = AgentOrbOverlay.orbSize

    @State private var breathe = false

    var body: some View {
        Image("AgentIcon")
            .resizable()
            .scaledToFill()
            .scaleEffect(1.25)
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay {
                TimelineView(.animation(paused: reduceMotion || !isActive)) { timeline in
                    let angle = Angle.degrees(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4) / 4 * 360)
                    Circle()
                        .strokeBorder(
                            AngularGradient(colors: IntelligenceSupport.gradientColors + [IntelligenceSupport.gradientColors[0]], center: .center, angle: angle),
                            lineWidth: isActive ? 2.5 : 0
                        )
                }
            }
            .background {
                Circle()
                    .fill(.intelligenceGradient())
                    .blur(radius: isActive ? 14 : 8)
                    .opacity(isActive ? 0.55 : 0.25)
                    .scaleEffect(isListening ? 1.4 : 1.1)
            }
            .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            .scaleEffect(breathe ? 1.04 : 1)
            .scaleEffect(isActive ? 1.06 : 1)
            .contentShape(Circle())
            .animation(.spring(response: 0.35, dampingFraction: 0.55), value: isActive)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { breathe = true }
            }
    }
}

// MARK: - Suggestions

/// "Ways to get started": chips that spring up from the orb one after another.
@available(iOS 26.0, macOS 26.0, *)
struct SuggestionStack: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let suggestions: [AssistantSuggestion]
    /// The chip a press from the orb is over, drawn as if hovered.
    var highlighted: AssistantSuggestion.ID?
    /// Where chip frames are reported, for press-and-slide from the orb.
    var coordinateSpace: String?
    /// Which side the chips line up on: the orb's side.
    var alignment: HorizontalAlignment = .trailing
    let onSelect: (AssistantSuggestion) -> Void

    @State private var revealed = false

    var body: some View {
        VStack(alignment: alignment, spacing: 8) {
            Text("Ways to get started")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .opacity(revealed ? 1 : 0)
                .animation(.easeOut(duration: 0.25).delay(0.1), value: revealed)

            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                // Closest to the orb pops first.
                let order = Double(suggestions.count - 1 - index)
                SuggestionChip(suggestion: suggestion, isHighlighted: highlighted == suggestion.id) { onSelect(suggestion) }
                    .background {
                        if let coordinateSpace {
                            GeometryReader { proxy in
                                Color.clear.preference(
                                    key: ChipFramesKey.self,
                                    value: [suggestion.id: proxy.frame(in: .named(coordinateSpace))]
                                )
                            }
                        }
                    }
                    .scaleEffect(revealed ? 1 : 0.5, anchor: alignment == .trailing ? .bottomTrailing : .bottomLeading)
                    .offset(y: revealed ? 0 : 18)
                    .opacity(revealed ? 1 : 0)
                    .animation(
                        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.58).delay(order * 0.05),
                        value: revealed
                    )
            }
        }
        .onAppear { revealed = true }
    }
}

/// Chip frames by suggestion, in the overlay's coordinate space.
struct ChipFramesKey: PreferenceKey {
    static var defaultValue: [AssistantSuggestion.ID: CGRect] { [:] }

    static func reduce(value: inout [AssistantSuggestion.ID: CGRect], nextValue: () -> [AssistantSuggestion.ID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct SuggestionChip: View {
    let suggestion: AssistantSuggestion
    var isHighlighted = false
    let action: () -> Void

    @State private var hovering = false

    private var isHovered: Bool { hovering || isHighlighted }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: suggestion.systemImage)
                    .font(.caption)
                    .foregroundStyle(suggestion.isGenerated ? AnyShapeStyle(.tint) : AnyShapeStyle(.blue.opacity(0.55)))
                Text(suggestion.text)
                    .font(.callout)
                    .lineLimit(1)
            }
            .foregroundStyle(.blue)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.blue.opacity(isHovered ? 0.2 : 0.12), in: .rect(cornerRadius: 10, style: .continuous))
            .background(.regularMaterial, in: .rect(cornerRadius: 10, style: .continuous))
            .scaleEffect(isHovered ? 1.03 : 1, anchor: .trailing)
        }
        .buttonStyle(AssistantPressStyle())
        .onHover { hovering in
            withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { self.hovering = hovering }
        }
    }
}

// MARK: - Input

@available(iOS 26.0, macOS 26.0, *)
struct AssistantInputBar: View {
    @Bindable var model: AssistantModel
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if case .denied(let message) = model.voice.state {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .onTapGesture { model.voice.dismissError() }
            }

            if let notice = model.cloudNotice {
                Label(notice, systemImage: "cloud")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: .rect(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            HStack(spacing: 8) {
                MicButton(voice: model.voice)
                CloudButton(model: model)

                TextField(model.voice.isListening ? "Listening…" : model.usesCloud && model.isCloudReady ? "Ask Gemini…" : "Type your message…", text: model.voice.isListening ? .constant(model.voice.transcript) : $model.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...3)
                    .focused(isFocused)
                    .onSubmit { model.submitDraft() }
                    .disabled(model.isBusy)

                Button {
                    model.submitDraft()
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.callout)
                        .foregroundStyle(canSend ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .keyboardShortcut(.return, modifiers: [])
                .accessibilityLabel("Send")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: .capsule)
            .overlay(Capsule().strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
        }
    }

    private var canSend: Bool {
        !model.isBusy && !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

@available(iOS 26.0, macOS 26.0, *)
private struct MicButton: View {
    let voice: VoiceInput

    var body: some View {
        Button {
            voice.toggle()
        } label: {
            ZStack {
                Circle()
                    .fill(voice.isListening ? Color.blue : Color.secondary.opacity(0.15))
                    .frame(width: 28, height: 28)
                    .overlay {
                        if voice.isListening {
                            Circle()
                                .stroke(.blue.opacity(0.35), lineWidth: 3)
                                .scaleEffect(1 + voice.level * 0.6)
                                .animation(.easeOut(duration: 0.1), value: voice.level)
                        }
                    }
                Image(systemName: "mic.fill")
                    .font(.caption)
                    .foregroundStyle(voice.isListening ? AnyShapeStyle(.white) : AnyShapeStyle(.blue))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(voice.isListening ? "Stop dictation" : "Dictate")
    }
}

/// Sends questions to Gemini instead of the on-device model while on.
@available(iOS 26.0, macOS 26.0, *)
private struct CloudButton: View {
    @Bindable var model: AssistantModel

    private var isOn: Bool { model.usesCloud && model.isCloudReady }

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { model.toggleCloud() }
        } label: {
            Image(systemName: isOn ? "cloud.fill" : "cloud")
                .font(.caption.weight(.semibold))
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.blue))
                .frame(width: 28, height: 28)
                .background {
                    Circle().fill(isOn ? AnyShapeStyle(.intelligenceGradient()) : AnyShapeStyle(Color.secondary.opacity(0.15)))
                }
                .scaleEffect(isOn ? 1.06 : 1)
        }
        .buttonStyle(.plain)
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: model.usesCloud)
        #endif
        .help(isOn ? "Asking Gemini. Click to keep questions on this device." : "Ask Gemini instead of the on-device model")
        .accessibilityLabel("Ask with Cloud")
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

// MARK: - Chat card

@available(iOS 26.0, macOS 26.0, *)
struct AssistantChatCard: View {
    @Bindable var model: AssistantModel
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    model.close()
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.title2.weight(.light))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                .accessibilityLabel("Close")

                Spacer()

                AgentOrb(isActive: model.isBusy, size: 22)
            }
            .padding([.horizontal, .top], 14)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(model.turns) { turn in
                            TurnView(model: model, turn: turn)
                                .id(turn.id)
                        }

                        if !model.isBusy, !model.followUps.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Any other questions?")
                                    .font(.subheadline)
                                ForEach(model.followUps) { suggestion in
                                    SuggestionChip(suggestion: suggestion) { model.ask(suggestion.text) }
                                }
                            }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .id("followUps")
                        }
                    }
                    .padding(14)
                }
                .scrollIndicators(.hidden)
                .onChange(of: model.turns) {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                        proxy.scrollTo(model.isBusy ? model.turns.last?.id as AnyHashable? : "followUps", anchor: .bottom)
                    }
                }
            }

            AssistantInputBar(model: model, isFocused: $isFieldFocused)
                .padding(12)
        }
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.regularMaterial)
                .overlay {
                    LinearGradient(colors: [.clear, .blue.opacity(0.08)], startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.separator.opacity(0.5), lineWidth: 0.5)
        }
        .intelligenceGlow(isActive: model.isBusy, cornerRadius: 22)
        .shadow(color: .black.opacity(0.15), radius: 24, y: 10)
    }
}

@available(iOS 26.0, macOS 26.0, *)
private struct TurnView: View {
    let model: AssistantModel
    let turn: AssistantModel.Turn

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer(minLength: 40)
                Text(turn.question)
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.secondary.opacity(0.14), in: .rect(cornerRadius: 12, style: .continuous))
            }
            .transition(.move(edge: .trailing).combined(with: .opacity))

            switch turn.status {
            case .thinking:
                ThinkingRow(label: model.liveStep(for: turn) ?? "Thinking")
                    .transition(.opacity)
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .answered(let reply):
                ReplyView(reply: reply, onTryCloud: { model.tryWithCloud(turn) }, isCloudReady: model.isCloudReady)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            }
        }
    }
}

/// The loading state: a shimmering line that names what the agent is doing right now.
@available(iOS 26.0, macOS 26.0, *)
private struct ThinkingRow: View {
    let label: String

    var body: some View {
        TimelineView(.animation) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(0..<3) { dot in
                        Circle()
                            .frame(width: 5, height: 5)
                            .opacity(0.3 + 0.7 * max(0, sin((phase * 2 - Double(dot) * 0.18) * .pi)))
                    }
                }
                .foregroundStyle(.intelligenceGradient())

                Text(label + "…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.25), value: label)
            }
        }
    }
}

@available(iOS 26.0, macOS 26.0, *)
private struct ReplyView: View {
    @Environment(CourseManager.self) private var courseManager

    let reply: AssistantReply
    let onTryCloud: () -> Void
    let isCloudReady: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let note = reply.note {
                Label(note, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if reply.isEmpty {
                Text("I couldn't find anything about that in your synced courses.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            ForEach(reply.sentences, id: \.self) { sentence in
                Text(sentence.text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let block = reply.block {
                BlockView(block: block)
            }

            HStack(spacing: 4) {
                Image(systemName: reply.tier == .cloud ? "cloud" : reply.tier == .onDevice ? "iphone" : "list.bullet.rectangle")
                Text(reply.tier == .cloud ? "Gemini" : reply.tier == .onDevice ? "On this device" : "From your course records")
                if reply.droppedCount > 0 {
                    Text("· \(reply.droppedCount) unsupported hidden")
                }
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)

            if reply.canTryCloud {
                if isCloudReady {
                    Button(action: onTryCloud) {
                        Label("Try with Cloud?", systemImage: "cloud")
                            .font(.callout.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                } else {
                    Text("Turn on Cloud Intelligence in Settings for a fuller answer.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Blocks

/// Records drawn the same way in every answer.
@available(iOS 26.0, macOS 26.0, *)
struct BlockView: View {
    let block: AssistantReply.Block

    var body: some View {
        switch block {
        case .records(let rows):
            VStack(spacing: 6) {
                ForEach(rows) { RecordRow(evidence: $0) }
            }
        case .week(let days):
            VStack(alignment: .leading, spacing: 10) {
                ForEach(days, id: \.date) { day in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(day.date, format: .dateTime.weekday(.wide))
                            .font(.subheadline)
                        ForEach(day.items) { WeekRow(evidence: $0) }
                    }
                }
            }
        case let .grade(_, overall, groups):
            VStack(spacing: 6) {
                if let overall {
                    HStack {
                        Text("Overall").font(.callout.weight(.semibold))
                        Spacer()
                        Text(percent(overall)).font(.callout.weight(.semibold).monospacedDigit())
                    }
                    .padding(.horizontal, 12)
                }
                ForEach(groups) { group in
                    HStack {
                        Text(group.title).font(.callout)
                        Spacer()
                        Text(group.facts.score.map(percent) ?? "N/A").font(.callout.monospacedDigit())
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(Color.secondary.opacity(0.1), in: .rect(cornerRadius: 6))
                }
            }
        }
    }

    private func percent(_ value: Double) -> String {
        "\(value.formatted(.number.precision(.fractionLength(0...1))))%"
    }
}

/// Course code in the course's color, the title, and the number that matters (a score or a date).
@available(iOS 26.0, macOS 26.0, *)
private struct RecordRow: View {
    @Environment(CourseManager.self) private var courseManager
    @Environment(AssistantModel.self) private var model
    let evidence: Evidence

    var body: some View {
        let isOpening = model.openingID == evidence.id
        Button(action: open) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    CourseCode(evidence: evidence)
                    Text(evidence.title)
                        .font(.callout)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(trailing)
                    .font(.callout.monospacedDigit())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isOpening ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1), in: .rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(isOpening ? 0.6 : 0), lineWidth: 1.5))
            .contentShape(.rect)
        }
        .buttonStyle(AssistantPressStyle())
        .sensoryFeedback(.selection, trigger: isOpening) { _, new in new }
    }

    private var trailing: String {
        let facts = evidence.facts
        if let score = facts.score {
            if let points = facts.pointsPossible, points > 0 {
                return "\((score / points * 100).formatted(.number.precision(.fractionLength(0))))%"
            }
            return score.formatted()
        }
        if let due = facts.dueDate { return due.formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
        if let posted = facts.postedAt { return posted.formatted(.relative(presentation: .named)) }
        return ""
    }

    private func open() {
        model.open(evidence)
    }
}

@available(iOS 26.0, macOS 26.0, *)
private struct WeekRow: View {
    @Environment(AssistantModel.self) private var model
    let evidence: Evidence

    var body: some View {
        let isExam = WeekLayout.isExam(evidence)
        let isOpening = model.openingID == evidence.id
        Button {
            model.open(evidence)
        } label: {
            HStack(spacing: 12) {
                if let start = evidence.facts.startDate {
                    Text(start, format: .dateTime.hour().minute())
                        .font(.callout.monospacedDigit())
                        .frame(width: 62, alignment: .leading)
                    Text(evidence.title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        CourseCode(evidence: evidence)
                        Text(evidence.title).font(.callout).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if evidence.facts.startDate == nil, let due = evidence.facts.dueDate {
                    Text(due, format: .dateTime.hour().minute())
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(isExam ? Color.green.opacity(0.3) : Color.secondary.opacity(0.1), in: .rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(isOpening ? 0.6 : 0), lineWidth: 1.5))
            .contentShape(.rect)
        }
        .buttonStyle(AssistantPressStyle())
        .sensoryFeedback(.selection, trigger: isOpening) { _, new in new }
    }
}

@available(iOS 26.0, macOS 26.0, *)
private struct CourseCode: View {
    @Environment(CourseManager.self) private var courseManager
    let evidence: Evidence

    var body: some View {
        let course = evidence.ref.courseID.flatMap { courseManager.course(withID: $0) }
        Text(course?.courseCode ?? evidence.facts.courseName ?? "")
            .font(.caption)
            .foregroundStyle(course?.rgbColors?.color ?? .accentColor)
            .lineLimit(1)
    }
}

/// Presses down a little with a quick spring, so every tap feels answered.
struct AssistantPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.965 : 1)
            .brightness(configuration.isPressed ? -0.03 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

enum AssistantNavigation {
    /// Opens a record through the app's deep-link path (the same one Spotlight uses).
    /// Where a record opens, looked up in the cache. Nil when it can't be found.
    @MainActor
    static func destination(for evidence: Evidence, courseManager: CourseManager) -> NavigationModel.Destination? {
        guard let link = AskRetrieval.deepLink(for: evidence),
              let separator = link.firstIndex(of: ":") else {
            switch evidence.ref.kind {
            case .calendarEvent: return .allCalendar
            case .toDo: return .allToDos
            default: return nil
            }
        }
        let kind = String(link[..<separator])
        let id = String(link[link.index(after: separator)...])
        let context = ModelContext.shared

        func first<T: PersistentModel>(_ predicate: Predicate<T>) -> T? {
            var descriptor = FetchDescriptor<T>(predicate: predicate)
            descriptor.fetchLimit = 1
            return try? context.fetch(descriptor).first
        }

        switch kind {
        case "course": return courseManager.course(withID: id).map { .course($0) }
        case "assignment": return first(#Predicate<Assignment> { $0.id == id }).map { .assignment($0) }
        case "announcement": return first(#Predicate<DiscussionTopic> { $0.id == id }).map { .announcement($0) }
        case "quiz": return first(#Predicate<Quiz> { $0.id == id }).map { .quiz($0) }
        case "page": return first(#Predicate<Page> { $0.id == id }).map { .page($0) }
        case "file":
            guard let file = first(#Predicate<File> { $0.id == id }), let courseID = evidence.ref.courseID else { return nil }
            return .file(file, courseID)
        case "todo": return .allToDos
        default: return nil
        }
    }

    @MainActor
    static func open(_ evidence: Evidence) {
        guard let link = AskRetrieval.deepLink(for: evidence) else { return }
        NotificationCenter.default.post(
            name: .openSpotlightDeepLink,
            object: nil,
            userInfo: [SpotlightDeepLinkUserInfoKey.identifier: link]
        )
    }
}
