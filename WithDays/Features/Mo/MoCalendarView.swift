import SwiftUI

/// Daito's month with each day's spending (left, red) and income (right, green); a band with the chosen day and its
/// balance; that day's records below. Swipe a record left to delete it (after asking), right to edit it.
struct MoCalendarView: View {
    var onSidebar: () -> Void

    @Environment(MoStore.self) private var mo
    @Environment(ToastCenter.self) private var toasts
    @AppStorage(SettingsKey.weekStart, store: AppGroup.defaults) private var weekStart = 1
    @State private var offset = 0
    @State private var selectedDate = CalendarMath.startOfDay(.now)
    @State private var editing: MoRecord?
    @State private var deleting: MoRecord?
    private let baseMonth = CalendarMath.startOfMonth(.now)

    private static let range = -600...600
    private static let rowHeight = GridMetrics.rowHeight

    var body: some View {
        VStack(spacing: 0) {
            WeekdayHeader(weekStart: weekStart)

            TabView(selection: $offset) {
                ForEach(Self.range, id: \.self) { index in
                    MoMonthGrid(month: month(index), selectedDate: selectedDate, rowHeight: Self.rowHeight) { day in
                        withAnimation(.snappy) {
                            selectedDate = day
                            offset = CalendarMath.months(from: baseMonth, to: day)
                        }
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: Self.rowHeight * 6)

            dayBand
            dayList
        }
        .sensoryFeedback(.selection, trigger: selectedDate)
        .toolbar {
            WithDaysBackItem(action: onSidebar)
            ToolbarItem(placement: .topBarLeading) {
                Text(Fmt.monthTitle(month(offset)))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color.brand)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(offset)))
                    .animation(.snappy, value: offset)
                    .fixedSize()
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                Button("今日", systemImage: "arrow.uturn.left", action: backToToday)
            }
        }
        .sheet(item: $editing) { record in
            MoRecordEditor(record: record)
        }
        .alert("この記録を削除しますか？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("削除", role: .destructive) {
                if let deleting { delete(deleting) }
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            if let deleting {
                Text("\(deleting.category)　\(MoFormat.signed(deleting))")
            }
        }
    }

    private func month(_ index: Int) -> Date {
        CalendarMath.addMonths(index, to: baseMonth)
    }

    private func backToToday() {
        withAnimation(.snappy) {
            offset = 0
            selectedDate = CalendarMath.startOfDay(.now)
        }
    }

    /// The chosen day, colored like Daito's band, and its balance on the right.
    private var dayBand: some View {
        let records = mo.records(on: selectedDate)
        let net = records.reduce(0) { $0 + ($1.kind == .income ? $1.amount : -$1.amount) }
        return HStack(spacing: 8) {
            Text(Fmt.fullDate(selectedDate))
                .monospacedDigit()
                .foregroundStyle(Color.dayNumber(weekday: CalendarMath.weekday(selectedDate), isHoliday: false))
                .contentTransition(.numericText(value: selectedDate.timeIntervalSince1970))
            Spacer(minLength: 8)
            if !records.isEmpty {
                Text(net == 0 ? "±0" : "\(net > 0 ? "+" : "-")\(MoFormat.amount(abs(net)))")
                    .monospacedDigit()
                    .foregroundStyle(net > 0 ? Color.moIncome : net < 0 ? Color.moExpense : Color.secondary)
                    .contentTransition(.numericText(value: Double(net)))
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .animation(.snappy, value: selectedDate)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground))
    }

    private var dayList: some View {
        let records = mo.records(on: selectedDate)
        return List {
            ForEach(records) { record in
                row(record)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = record }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button { deleting = record } label: {
                            Image(systemName: "trash")
                        }
                        .tint(.red)
                    }
                    .swipeActions(edge: .leading) {
                        Button { editing = record } label: {
                            Image(systemName: "pencil")
                        }
                        .tint(.brand)
                    }
            }
        }
        .listStyle(.plain)
        .overlay {
            if records.isEmpty {
                Text("この日の記録はありません")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ record: MoRecord) -> some View {
        HStack(spacing: 12) {
            MoIcon(name: record.icon, size: 19)
                .foregroundStyle(record.kind.color)
                .frame(width: 38, height: 38)
                .background(Circle().fill(record.kind.color.opacity(0.12)))
            VStack(alignment: .leading, spacing: 1) {
                Text(record.category)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                if !record.memo.isEmpty {
                    Text(record.memo)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(MoFormat.signed(record))
                .font(MoFormat.number(18))
                .monospacedDigit()
                .foregroundStyle(record.kind.color)
        }
        .padding(.vertical, 2)
    }

    private func delete(_ record: MoRecord) {
        guard let removed = mo.delete(record.id) else { return }
        toasts.show("記録を削除しました") {
            mo.restore(removed.record, at: removed.index)
        }
    }
}

/// Six weeks of one month, laid out like the calendar's grid.
private struct MoMonthGrid: View {
    let month: Date
    let selectedDate: Date
    let rowHeight: CGFloat
    var onSelect: (Date) -> Void

    @Environment(MoStore.self) private var mo
    @Environment(CalendarStore.self) private var store
    @AppStorage(SettingsKey.weekStart, store: AppGroup.defaults) private var weekStart = 1

    var body: some View {
        let days = CalendarMath.gridDays(for: month, weekStart: weekStart)
        let end = CalendarMath.addDays(42, to: days[0])
        let totals = mo.dailyTotals(from: days[0], to: end)
        let holidays = store.holidays(from: days[0], to: end)

        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<6, id: \.self) { row in
                GridRow {
                    ForEach(0..<7, id: \.self) { column in
                        let day = days[row * 7 + column]
                        cell(day, totals: totals[day], isHoliday: holidays.contains(day))
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func cell(_ day: Date, totals: (expense: Int, income: Int)?, isHoliday: Bool) -> some View {
        let isToday = CalendarMath.isSameDay(day, .now)
        let isSelected = CalendarMath.isSameDay(day, selectedDate)
        return ZStack(alignment: .topLeading) {
            if isSelected {
                RoundedRectangle(cornerRadius: GridMetrics.cornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
                    .padding(1)
            }
            Rectangle()
                .fill(isSelected ? Color.brand : Color.dayLine)
                .frame(height: 1)
                .padding(.horizontal, 3)
                .offset(y: 20)
            Text("\(CalendarMath.day(day))")
                .font(.system(size: 12, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(isToday ? Color.white : Color.dayNumber(weekday: CalendarMath.weekday(day), isHoliday: isHoliday))
                .frame(minWidth: 18, minHeight: 18)
                .background { if isToday { Circle().fill(Color.brand) } }
                .padding(.leading, 2)
                .padding(.top, 1)
            VStack(spacing: 0) {
                Text(totals.map { $0.expense > 0 ? "-" + MoFormat.amount($0.expense) : " " } ?? " ")
                    .foregroundStyle(Color.moExpense)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(totals.map { $0.income > 0 ? "+" + MoFormat.amount($0.income) : " " } ?? " ")
                    .foregroundStyle(Color.moIncome)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .padding(.horizontal, 3)
            .padding(.top, GridMetrics.laneTop)
        }
        .frame(maxWidth: .infinity)
        .frame(height: rowHeight, alignment: .topLeading)
        .opacity(CalendarMath.isSameMonth(day, month) ? 1 : 0.35)
        .contentShape(Rectangle())
        .onTapGesture { onSelect(day) }
    }
}
