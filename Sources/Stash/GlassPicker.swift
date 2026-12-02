import SwiftUI

/// A keyboard hint shown in the picker's footer, e.g. `⏎ paste`.
struct KeyHint: Identifiable {
    let keys: String
    let label: String
    var id: String { keys + label }
}

/// Shared Liquid Glass layout for both pickers: a floating glass search capsule above a
/// glass card holding the result list, a detail pane and a hint bar. The two glass shapes
/// share a `GlassEffectContainer` so they render and blend as one material.
struct PickerScaffold<SearchField: View, Results: View, Detail: View>: View {
    let hints: [KeyHint]
    /// When false, `results` fills the whole card (e.g. a setup screen) and `detail` is hidden.
    var showsDetail = true
    @ViewBuilder let searchField: SearchField
    @ViewBuilder let results: Results
    @ViewBuilder let detail: Detail

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 12) {
                HStack(spacing: 12) { searchField }
                    .font(.system(size: 22))
                    .padding(.horizontal, 22)
                    .frame(height: 60)
                    .glassEffect(.regular, in: .capsule)

                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        if showsDetail {
                            results
                                .frame(width: 390)
                            Divider().opacity(0.6)
                            detail
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        } else {
                            results
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    Divider().opacity(0.6)
                    HintBar(hints: hints)
                }
                .glassEffect(.regular, in: .rect(cornerRadius: 28))
            }
            // Room inside the clear window for the glass edge highlights and shadow.
            .padding(18)
        }
    }
}

/// A scrolling result list whose selection highlight slides between rows.
struct ResultList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let selectedIndex: Int?
    let onSelect: (Int) -> Void
    let onChoose: (Int) -> Void
    @ViewBuilder let row: (Item, Int, Bool) -> Row

    @Namespace private var highlight

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let isSelected = index == selectedIndex
                        row(item, index, isSelected)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(Color.accentColor.opacity(0.24))
                                        .matchedGeometryEffect(id: "highlight", in: highlight)
                                }
                            }
                            .contentShape(.rect(cornerRadius: 14))
                            .id(item.id)
                            .onTapGesture(count: 2) { onChoose(index) }
                            .onTapGesture { onSelect(index) }
                    }
                }
                .padding(8)
                .animation(.snappy(duration: 0.2), value: selectedIndex)
            }
            .scrollIndicators(.never)
            .onChange(of: selectedIndex) { _, index in
                guard let index, items.indices.contains(index) else { return }
                proxy.scrollTo(items[index].id)
            }
        }
    }
}

/// Icon, title, subtitle and optional trailing keycap for one result.
struct ResultRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String?
    let accessory: String?

    var body: some View {
        HStack(spacing: 12) {
            SymbolTile(symbol: symbol, tint: tint, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let accessory {
                Keycap(keys: accessory)
            }
        }
    }
}

/// An SF Symbol on a softly tinted rounded tile.
struct SymbolTile: View {
    let symbol: String
    let tint: Color
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.16), in: .rect(cornerRadius: size * 0.3, style: .continuous))
    }
}

struct Keycap: View {
    let keys: String

    var body: some View {
        Text(keys)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary.opacity(0.7), in: .rect(cornerRadius: 5, style: .continuous))
    }
}

/// A small coloured capsule label, e.g. "Pinned".
struct Badge: View {
    let text: String
    let symbol: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.15), in: .capsule)
    }
}

private struct HintBar: View {
    let hints: [KeyHint]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(hints) { hint in
                HStack(spacing: 5) {
                    Keycap(keys: hint.keys)
                    Text(hint.label)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }
}
