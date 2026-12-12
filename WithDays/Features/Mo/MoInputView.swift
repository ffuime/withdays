import SwiftUI

/// Record money: 支出 / 収入 and the day on top, the amount, the categories in a row (tapping one records and keeps
/// the screen open for the next), a memo, and the keypad. Holding the categories opens their list.
struct MoInputView: View {
    @Binding var kind: MoKind

    @Environment(MoStore.self) private var mo
    @Environment(ToastCenter.self) private var toasts
    @State private var digits = ""
    @State private var memo = ""
    /// The day it's recorded on; today unless another day is picked.
    @State private var day = CalendarMath.startOfDay(.now)
    @State private var pickingDay = false
    @State private var categorySheet: MoCategorySheet.Target?
    @State private var showCategoryList = false
    @State private var shake = 0
    @State private var saved = 0
    @FocusState private var memoFocused: Bool
    @Namespace private var kindSwitch

    /// Up to 15 digits; long amounts shrink to stay on one line.
    private static let maxDigits = 15

    private var isToday: Bool { CalendarMath.isSameDay(day, .now) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                kindPicker
                Spacer(minLength: 0)
                dayButton
            }
            .padding(.leading, 30)
            .padding(.trailing, 16)
            .padding(.top, 10)

            amount
                .padding(.leading, 30)
                .padding(.trailing, 20)
                .padding(.top, 18)

            categories
                .padding(.top, 18)

            memoField
                .padding(.leading, 30)
                .padding(.trailing, 20)
                .padding(.top, 10)

            Spacer(minLength: 8)

            MoKeypad(color: kind.color, onDigit: type, onDelete: deleteLast, onClear: { digits = "" })
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture { memoFocused = false }
        .sensoryFeedback(.success, trigger: saved)
        .sensoryFeedback(.error, trigger: shake)
        .sensoryFeedback(.impact(weight: .medium), trigger: showCategoryList) { _, new in new }
        .sheet(item: $categorySheet) { target in
            MoCategorySheet(target: target, kind: kind)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showCategoryList) {
            MoCategoryListSheet(kind: kind)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $pickingDay) {
            MoDayPicker(day: $day, color: kind.color)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: Top: kind and day

    /// 支出 | 収入 in one capsule; the colour slides to the chosen side.
    private var kindPicker: some View {
        HStack(spacing: 0) {
            ForEach(MoKind.allCases, id: \.self) { item in
                Button {
                    withAnimation(.snappy) { kind = item }
                } label: {
                    Text(item.label)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(kind == item ? Color.white : Color.secondary)
                        .frame(width: 72, height: 36)
                        .background {
                            if kind == item {
                                Capsule()
                                    .fill(item.color)
                                    .matchedGeometryEffect(id: "kind", in: kindSwitch)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .accessibilityElement(children: .contain)
    }

    /// 今日, or the picked day (tinted so it isn't missed). Tap to choose.
    private var dayButton: some View {
        Button {
            memoFocused = false
            pickingDay = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.system(size: 14, weight: .semibold))
                Text(isToday ? "今日" : MoFormat.shortDay(day))
                    .font(.system(size: 15, weight: .bold))
                    .monospacedDigit()
            }
            .foregroundStyle(isToday ? Color.primary : Color.white)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Capsule().fill(isToday ? Color.primary.opacity(0.06) : kind.color))
        }
        .buttonStyle(.plain)
        .animation(.snappy, value: isToday)
        .accessibilityLabel("記録する日：\(Fmt.fullDate(day))")
    }

    // MARK: Amount

    /// The amount in the kind's color, and the day's balance under it.
    private var amount: some View {
        let records = mo.records(on: day)
        let net = records.reduce(0) { $0 + ($1.kind == .income ? $1.amount : -$1.amount) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("¥")
                    .font(MoFormat.number(28))
                    .foregroundStyle(kind.color.opacity(0.75))
                Text(digits.isEmpty ? "0" : MoFormat.amount(Int(digits) ?? 0))
                    .font(MoFormat.number(56))
                    .monospacedDigit()
                    .foregroundStyle(digits.isEmpty ? kind.color.opacity(0.35) : kind.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.2), value: digits)
                Spacer(minLength: 0)
            }
            .animation(.snappy, value: kind)
            .keyframeAnimator(initialValue: 0.0, trigger: shake) { content, x in
                content.offset(x: x)
            } keyframes: { _ in
                KeyframeTrack {
                    LinearKeyframe(-10, duration: 0.05)
                    LinearKeyframe(10, duration: 0.05)
                    LinearKeyframe(-6, duration: 0.05)
                    LinearKeyframe(6, duration: 0.05)
                    LinearKeyframe(0, duration: 0.05)
                }
            }
            HStack(spacing: 4) {
                Text("\(isToday ? "今日" : MoFormat.shortDay(day))の収支")
                Text(net == 0 ? "¥0" : "\(net > 0 ? "+" : "-")¥\(MoFormat.amount(abs(net)))")
                    .foregroundStyle(net > 0 ? Color.moIncome : net < 0 ? Color.moExpense : Color.secondary)
                    .contentTransition(.numericText(value: Double(net)))
            }
            .font(.system(size: 13, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .animation(.snappy, value: net)
        }
    }

    // MARK: Categories

    /// One row, sideways; four and a half fit across so it's clear there's more.
    private var categories: some View {
        let list = mo.categories(kind)
        let ready = !digits.isEmpty
        return GeometryReader { geo in
            let width = (geo.size.width - 30) / 4.5
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(list) { category in
                        MoCategoryTile(category: category, color: kind.color, ready: ready) { tap(category) }
                            .frame(width: width)
                    }
                    Button { categorySheet = .new } label: {
                        VStack(spacing: 6) {
                            Circle()
                                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                                .frame(width: 56, height: 56)
                                .overlay {
                                    Image(systemName: "plus")
                                        .font(.system(size: 20, weight: .semibold))
                                }
                            Text("追加")
                                .font(.system(size: 11, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.secondary)
                        .frame(width: width)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(MoTileStyle())
                    .accessibilityLabel("カテゴリを追加")
                }
                .padding(.leading, 22)
                .padding(.trailing, 8)
            }
            .scrollIndicators(.hidden)
            .animation(.snappy, value: list)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                    memoFocused = false
                    showCategoryList = true
                }
            )
        }
        .frame(height: 84)
    }

    /// No box: an icon and the field.
    private var memoField: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
            TextField("メモ", text: $memo)
                .font(.system(size: 15))
                .focused($memoFocused)
                .submitLabel(.done)
            if !memo.isEmpty {
                Button { memo = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(height: 36)
        .animation(.snappy, value: memo.isEmpty)
    }

    // MARK: Actions

    private func type(_ key: String) {
        let next = digits + key
        guard next.count <= Self.maxDigits else {
            shake += 1
            return
        }
        // No leading zeros: "0" then "5" is just 5.
        digits = Int(next).map { $0 == 0 ? "" : String($0) } ?? digits
    }

    private func deleteLast() {
        guard !digits.isEmpty else { return }
        digits.removeLast()
    }

    private func tap(_ category: MoCategory) {
        // A category before an amount: the amount shakes to say what's missing.
        guard let amount = Int(digits), amount > 0 else {
            shake += 1
            return
        }
        let record = mo.add(amount: amount, kind: kind, category: category,
                            memo: memo.trimmingCharacters(in: .whitespacesAndNewlines), date: recordDate)
        digits = ""
        memo = ""
        memoFocused = false
        saved += 1
        let when = isToday ? "" : "（\(MoFormat.shortDay(day))）"
        toasts.show("\(category.label)：¥\(MoFormat.amount(amount))\(when)") {
            _ = mo.delete(record.id)
        }
    }

    /// Now, or the picked day at this time of day (so its records keep an order).
    private var recordDate: Date {
        guard !isToday else { return .now }
        let calendar = CalendarMath.calendar
        let time = calendar.dateComponents([.hour, .minute, .second], from: .now)
        return calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: time.second ?? 0, of: day) ?? day
    }
}

/// Choosing the day to record on: today and yesterday at a tap, or any day on the calendar.
private struct MoDayPicker: View {
    @Binding var day: Date
    let color: Color

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    quick("今日", CalendarMath.startOfDay(.now))
                    quick("昨日", CalendarMath.addDays(-1, to: CalendarMath.startOfDay(.now)))
                }
                .padding(.horizontal, 16)
                DatePicker("日付", selection: Binding(get: { day }, set: { day = CalendarMath.startOfDay($0) }),
                           in: ...Date.now, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .tint(color)
                    .padding(.horizontal, 8)
            }
            .navigationTitle("記録する日")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "checkmark") }
                        .buttonStyle(.glassProminent)
                        .tint(color)
                }
            }
        }
    }

    private func quick(_ title: String, _ target: Date) -> some View {
        let chosen = CalendarMath.isSameDay(day, target)
        return Button {
            day = target
            dismiss()
        } label: {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(chosen ? Color.white : Color.primary)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(Capsule().fill(chosen ? color : Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
    }
}

/// One category: its icon in a tinted circle, and its name. Dimmed until there's an amount.
private struct MoCategoryTile: View {
    let category: MoCategory
    let color: Color
    let ready: Bool
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 6) {
                Circle()
                    .fill(ready ? color.opacity(0.14) : Color.primary.opacity(0.05))
                    .frame(width: 56, height: 56)
                    .overlay {
                        MoIcon(name: category.icon, size: 24)
                            .foregroundStyle(ready ? color : Color.secondary)
                    }
                Text(category.label)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(ready ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(MoTileStyle())
        .animation(.snappy(duration: 0.2), value: ready)
        .accessibilityLabel(category.label)
    }
}

/// A tile sinks a little while pressed.
private struct MoTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// 1–9, 00, 0 and delete as plain figures, no keys drawn. Holding delete clears everything.
private struct MoKeypad: View {
    let color: Color
    var onDigit: (String) -> Void
    var onDelete: () -> Void
    var onClear: () -> Void

    @State private var tick = 0

    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "00", "0", "delete"]

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(0..<4, id: \.self) { row in
                GridRow {
                    ForEach(0..<3, id: \.self) { column in
                        key(keys[row * 3 + column])
                    }
                }
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: tick)
    }

    @ViewBuilder
    private func key(_ key: String) -> some View {
        Button {
            tick += 1
            if key == "delete" { onDelete() } else { onDigit(key) }
        } label: {
            Group {
                if key == "delete" {
                    Image(systemName: "delete.left")
                        .font(.system(size: 24, weight: .regular))
                        .foregroundStyle(.primary)
                } else {
                    Text(key)
                        .font(MoFormat.number(30))
                        .foregroundStyle(.primary)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(MoKeyStyle())
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.55).onEnded { _ in
                guard key == "delete" else { return }
                tick += 1
                onClear()
            }
        )
        .accessibilityLabel(key == "delete" ? "1文字消す" : key)
    }
}

/// Keys dip while pressed.
private struct MoKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.45 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
