import SwiftUI
import BeachStatus

/// The city picker and two column, top-to-bottom ramp list. Keep the
/// picture's framing even for an eight-ramp city. Additional pages handle
/// changes to the county roster without making any ramp unreachable.
struct RampsBox: View {
    static let pageSize = 8
    let city: String
    let rows: [TVRampRowModel]
    let verdict: TVVerdictModel
    let zoom: Bool
    @Binding var page: Int
    let focus: FocusState<RootFocus?>.Binding
    let onCycleCity: (Int) -> Void
    let onSelect: (TVRampRowModel) -> Void
    let onReturn: () -> Void

    private var start: Int { page * Self.pageSize }
    private var visible: ArraySlice<TVRampRowModel> {
        rows.dropFirst(start).prefix(Self.pageSize)
    }

    private var prediction: String? {
        guard case .ramp(let id) = focus.wrappedValue,
              let row = rows.first(where: { $0.id == id }),
              let prediction = row.nextLabel else { return nil }
        return "\(row.name) · \(prediction)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: zoom ? 7 : 17) {
            header
            Text(verdict.headline)
                .tv(zoom ? 42 : 52, .extraBold, tracking: -0.025)
            Group {
                if let prediction {
                    Text(prediction).tv(29).minimumScaleFactor(0.75)
                } else {
                    ViewThatFits(in: .horizontal) {
                        if let aside = verdict.aside {
                            Text("\(verdict.detail)  ·  \(aside)").tv(29).fixedSize()
                        }
                        Text(verdict.detail).tv(29).minimumScaleFactor(0.75)
                    }
                }
            }
            .foregroundStyle(TVInk.typeMuted)
            HStack(alignment: .top, spacing: 72) {
                let split = (visible.count + 1) / 2
                column(visible.prefix(split))
                column(visible.dropFirst(split))
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .foregroundStyle(TVInk.type)
        .padding(.horizontal, TVMetrics.sidePad)
        .padding(.top, zoom ? 16 : 32)
        .onChange(of: rows.map(\.id)) {
            if case .ramp(let id) = focus.wrappedValue,
               let index = rows.firstIndex(where: { $0.id == id }) {
                page = index / Self.pageSize
            } else {
                page = 0
                focus.wrappedValue = .rampsHeader
            }
        }
    }

    private var header: some View {
        Button { onCycleCity(1) } label: {
            HStack {
                Text("Beach driving").tvLabel(24, color: TVInk.typeMuted)
                if rows.count > Self.pageSize {
                    Text("\(start + 1)–\(start + visible.count) of \(rows.count)").tv(24)
                }
                Spacer()
                Text("‹    \(city)    ›").tv(36, .bold).foregroundStyle(TVInk.sand)
                    .underline(focus.wrappedValue == .rampsHeader)
                Spacer()
                Text("Back to surf ↑").tv(30, .bold).foregroundStyle(TVInk.sand)
            }
        }
        .buttonStyle(BareButtonStyle())
        .focused(focus, equals: .rampsHeader)
        .accessibilityIdentifier("rampsHeader")
        .accessibilityValue(city)
        .onMoveCommand { direction in
            switch direction {
            case .left: onCycleCity(-1)
            case .right: onCycleCity(1)
            case .up: onReturn()
            case .down: move(to: start)
            @unknown default: break
            }
        }
    }

    private func column(_ items: ArraySlice<TVRampRowModel>) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { row in
                let focused = focus.wrappedValue == .ramp(row.id)
                Button { onSelect(row) } label: {
                    HStack(spacing: 16) {
                        Text(row.name).tv(zoom ? 28 : 31, .semiBold)
                        Spacer(minLength: 0)
                        Text(row.nowLabel).tv(28, .bold)
                            .foregroundStyle(row.isClosed ? TVInk.closureText : TVInk.type)
                    }
                    .minimumScaleFactor(0.72)
                    .padding(.horizontal, 14)
                    .frame(height: zoom ? 54 : 76)
                    .background(focused ? TVInk.track : Color.clear)
                    .overlay(alignment: .leading) {
                        if focused { Rectangle().fill(TVInk.sand).frame(width: 6) }
                    }
                    .overlay(alignment: .top) { Rectangle().fill(TVInk.rule).frame(height: 2) }
                }
                .buttonStyle(BareButtonStyle())
                .focused(focus, equals: .ramp(row.id))
                .accessibilityIdentifier("rampRow.\(row.id)")
                .onMoveCommand { direction in
                    guard let i = rows.firstIndex(where: { $0.id == row.id }) else { return }
                    if direction == .up { move(to: i - 1) }
                    if direction == .down { move(to: i + 1) }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func move(to index: Int) {
        if index < 0 { focus.wrappedValue = .rampsHeader; return }
        guard rows.indices.contains(index) else { return }
        let target = RootFocus.ramp(rows[index].id)
        if visible.indices.contains(index) {
            focus.wrappedValue = target
        } else {
            page = index / Self.pageSize
            DispatchQueue.main.async { focus.wrappedValue = target }
        }
    }
}
