import SwiftUI

enum MoTab {
    case calendar, stats
}

/// Fince: the household budget. Two tabs (カレンダー, 統計); the input screen waits behind a tab on the right edge and
/// slides in when it's tapped or pulled, over everything, until its own tab on the left takes it back.
struct MoView: View {
    var onSidebar: () -> Void

    @Environment(ToastCenter.self) private var toasts
    @State private var tab = MoTab.calendar
    /// The input's 支出 / 収入, which also colors the edge tabs.
    @State private var kind = MoKind.expense
    @State private var inputOpen = false
    /// How far a finger has pulled the input in (negative) or pushed it out (positive), in points.
    @State private var drag: CGFloat = 0

    private static let open = Animation.spring(response: 0.48, dampingFraction: 0.86)

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack {
                tabs
                    .overlay(alignment: .trailing) {
                        MoEdgeTab(facing: .left, color: kind.color, symbol: "plus", label: "記録する")
                            .offset(x: inputOpen ? 40 : max(drag, -width) * 0.15)
                            .opacity(inputOpen ? 0 : 1)
                            .onTapGesture { show(true) }
                            .gesture(pull(width: width, opening: true))
                    }
                    .overlay(alignment: .trailing) {
                        Color.clear
                            .frame(width: 18)
                            .contentShape(Rectangle())
                            .gesture(pull(width: width, opening: true))
                            .allowsHitTesting(!inputOpen)
                    }

                MoInputView(kind: $kind)
                    .ignoresSafeArea(.keyboard, edges: .bottom)
                    .overlay(alignment: .top) {
                        if let toast = toasts.current, inputOpen {
                            UndoToastView(toast: toast) { toasts.performUndo() }
                                .padding(.horizontal, 20)
                                .padding(.top, 54)
                                .id(toast.id)
                        }
                    }
                    .frame(width: width)
                    .background(Color(.systemBackground).ignoresSafeArea())
                    .overlay(alignment: .leading) {
                        MoEdgeTab(facing: .right, color: kind.color, symbol: "chevron.left", label: "戻る")
                            .onTapGesture { show(false) }
                            .gesture(pull(width: width, opening: false))
                    }
                    .offset(x: inputOffset(width))
                    .allowsHitTesting(inputOpen)
            }
        }
        .toolbar(inputOpen ? .hidden : .automatic, for: .navigationBar)
        .sensoryFeedback(.impact(weight: .light), trigger: inputOpen)
    }

    private var tabs: some View {
        ZStack {
            switch tab {
            case .calendar:
                MoCalendarView(onSidebar: onSidebar)
                    .transition(.opacity)
            case .stats:
                MoStatsView(onSidebar: onSidebar)
                    .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.25), value: tab)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                if let toast = toasts.current, !inputOpen {
                    UndoToastView(toast: toast) { toasts.performUndo() }
                        .padding(.horizontal, 20)
                        .id(toast.id)
                }
                MoTabBar(tab: $tab)
            }
        }
    }

    private func inputOffset(_ width: CGFloat) -> CGFloat {
        let base = inputOpen ? 0 : width + 24
        return min(max(base + drag, 0), width + 24)
    }

    private func show(_ open: Bool) {
        withAnimation(Self.open) {
            inputOpen = open
            drag = 0
        }
    }

    /// Pulling the input in from the right edge, or out by its tab on the left.
    private func pull(width: CGFloat, opening: Bool) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { value in
                let x = value.translation.width
                drag = opening ? min(x, 0) : max(x, 0)
            }
            .onEnded { value in
                let moved = opening ? -value.predictedEndTranslation.width : value.predictedEndTranslation.width
                show(opening ? moved > width * 0.3 : !(moved > width * 0.3))
            }
    }
}

/// The bulge on a screen's edge: a soft curve out of the edge with a symbol in it, filled with the input's color.
struct MoEdgeTab: View {
    enum Facing { case left, right }

    let facing: Facing
    let color: Color
    let symbol: String
    let label: String

    var body: some View {
        MoEdgeShape(facing: facing)
            .fill(color)
            .frame(width: 30, height: 128)
            .overlay(alignment: facing == .left ? .trailing : .leading) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22)
            }
            .contentShape(Rectangle().inset(by: -8))
            .animation(.snappy, value: color)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
    }
}

/// Flat on the screen's edge, round where it reaches into the screen.
struct MoEdgeShape: Shape {
    let facing: MoEdgeTab.Facing

    func path(in rect: CGRect) -> Path {
        let edge = facing == .left ? rect.maxX : rect.minX
        let tip = facing == .left ? rect.minX : rect.maxX
        var path = Path()
        path.move(to: CGPoint(x: edge, y: rect.minY))
        path.addCurve(to: CGPoint(x: tip, y: rect.midY),
                      control1: CGPoint(x: edge, y: rect.minY + rect.height * 0.28),
                      control2: CGPoint(x: tip, y: rect.minY + rect.height * 0.24))
        path.addCurve(to: CGPoint(x: edge, y: rect.maxY),
                      control1: CGPoint(x: tip, y: rect.maxY - rect.height * 0.24),
                      control2: CGPoint(x: edge, y: rect.maxY - rect.height * 0.28))
        path.closeSubpath()
        return path
    }
}

private struct MoTabBar: View {
    @Binding var tab: MoTab

    var body: some View {
        HStack(spacing: 0) {
            item(.calendar, icon: "calendar", label: "カレンダー")
            item(.stats, icon: "chart.pie.fill", label: "統計")
        }
        .frame(width: 220, height: 60)
        .glassEffect(.regular, in: .capsule)
        .padding(.bottom, 8)
        .sensoryFeedback(.selection, trigger: tab)
    }

    private func item(_ target: MoTab, icon: String, label: String) -> some View {
        Button { tab = target } label: {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .symbolEffect(.bounce, value: tab == target)
                Text(label)
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(tab == target ? Color.brand : Color.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
