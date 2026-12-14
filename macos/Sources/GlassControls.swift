import SwiftUI

extension View {
    func pageMenuStyle() -> some View {
        menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    /// Keep the entire control group on one surface. Child controls handle presses.
    @ViewBuilder func floatingControlBar() -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: .capsule)
        } else {
            background(.regularMaterial, in: Capsule())
        }
    }

    @ViewBuilder func floatingReaderButton() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glass).controlSize(.large)
        } else {
            buttonStyle(.bordered).controlSize(.large)
        }
    }
}

struct CatalogSegments<Value: Hashable>: View {
    let title: String
    let values: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(values, id: \.self) { value in
                Text(label(value)).tag(value)
            }
        }
        .labelsHidden()
        .allowsWindowActivationEvents()
    }
}

/// Preview while dragging, commit on release, and follow the reading direction.
struct NativeScrubSlider: View {
    let title: String
    let range: ClosedRange<Double>
    let value: Double
    @Binding var preview: Double?
    var step: Double = 1
    var reversed = false
    let commit: (Double) -> Void
    @State private var draft: Double?
    @State private var editing = false
    @Environment(\.isEnabled) private var enabled

    static func snapped(_ raw: Double, in range: ClosedRange<Double>, step: Double) -> Double {
        let clamped = min(range.upperBound, max(range.lowerBound, raw))
        guard step > 0 else { return clamped }
        let steps = ((clamped - range.lowerBound) / step).rounded()
        return min(range.upperBound, max(range.lowerBound, range.lowerBound + steps * step))
    }

    private func clamped(_ x: Double) -> Double {
        min(range.upperBound, max(range.lowerBound, x))
    }

    private func finish(_ target: Double) {
        draft = nil
        preview = nil
        if enabled && target != value { commit(target) }
    }

    private var binding: Binding<Double> {
        Binding(
            get: { clamped(draft ?? preview ?? value) },
            set: { next in
                let target = Self.snapped(next, in: range, step: step)
                if editing {
                    draft = target
                    if preview != target { preview = target }
                } else {
                    finish(target)
                }
            }
        )
    }

    var body: some View {
        Slider(
            value: binding, in: range,
            label: { Text(title) },
            onEditingChanged: { active in
                editing = active
                if active {
                    let start = clamped(value)
                    draft = start
                    preview = start
                } else {
                    let target = Self.snapped(draft ?? preview ?? value, in: range, step: step)
                    finish(target)
                }
            }
        )
        .labelsHidden()
        .environment(\.layoutDirection, reversed ? .rightToLeft : .leftToRight)
        .allowsWindowActivationEvents()
        .help(title)
        .onChange(of: value) { _, _ in
            if !editing { draft = nil }
        }
        .onDisappear {
            editing = false
            draft = nil
            preview = nil
        }
    }
}

struct FloatingCatalogPager: View {
    let page: Int
    let count: Int
    let continuousScroll: Bool
    let online: Bool
    let busy: Bool
    let hasPrevious: Bool
    let hasNext: Bool
    let hasLast: Bool
    let showReturnHome: Bool
    let maximumJumpPage: Int?
    let onMove: (Int) -> Void
    let onGoHome: () -> Void
    let onGoLast: () -> Void
    let onJump: (Int) -> Void
    let onLoadNext: (() -> Void)?
    let onToggleContinuous: ((Bool) -> Void)?

    @State private var jumping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pageLabel: String {
        page > 0 ? "第 \(page) 页" : (hasNext ? "当前页" : "末页")
    }

    var body: some View {
        let continuous = continuousScroll && online
        HStack(spacing: 0) {
            if continuous {
                pageMenuButton(leadingInset: 14, trailingInset: showReturnHome ? 10 : 14)
            } else {
                PageControlButton(symbol: "chevron.left", label: "上一页", enabled: !busy && hasPrevious) {
                    onMove(-1)
                }
                pillDivider
                pageMenuButton(leadingInset: 12, trailingInset: 12)
                pillDivider
                PageControlButton(symbol: "chevron.right", label: "下一页", enabled: !busy && hasNext) {
                    onMove(1)
                }
            }
            if showReturnHome {
                pillDivider
                PageControlButton(
                    symbol: continuous ? "arrow.up.to.line" : "backward.end",
                    label: page == 1 ? "回到顶部" : "一键回到首页",
                    enabled: !busy, action: onGoHome
                )
                .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .frame(height: 36)
        .floatingControlBar()
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: page)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: showReturnHome)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: continuousScroll)
        .allowsWindowActivationEvents()
    }

    private func pageMenuButton(leadingInset: CGFloat, trailingInset: CGFloat) -> some View {
        Menu {
            Button("跳至指定页码…", systemImage: "number") { jumping = true }
            Button("回到首页顶部", systemImage: "arrow.up.to.line", action: onGoHome)
                .disabled(busy)
            if hasLast {
                Button("末页", systemImage: "forward.end", action: onGoLast)
                    .disabled(busy)
            }
            if online {
                if let onLoadNext, continuousScroll && hasNext {
                    Button("加载下一页", systemImage: "arrow.down.circle", action: onLoadNext)
                        .disabled(busy)
                }
                if let onToggleContinuous {
                    Divider()
                    Button(
                        continuousScroll ? "切换为传统分页" : "切换为连续滚动",
                        systemImage: continuousScroll ? "rectangle.split.2x1" : "scroll"
                    ) {
                        onToggleContinuous(!continuousScroll)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                if busy {
                    ProgressView().controlSize(.mini)
                }
                Text(pageLabel)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, leadingInset)
            .padding(.trailing, trailingInset)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .pageMenuStyle()
        .disabled(busy)
        .help("当前\(pageLabel)（共 \(count) 项），点按跳转页码或切换模式")
        .accessibilityLabel("当前\(pageLabel)，打开翻页菜单")
        .popover(isPresented: $jumping) {
            CatalogJump(maximum: maximumJumpPage, jump: onJump)
        }
    }

    private var pillDivider: some View {
        Divider()
            .frame(height: 16)
            .accessibilityHidden(true)
    }
}

struct PageControlButton: View {
    let symbol: String
    let label: String
    var help: String? = nil
    var compact = false
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.callout.weight(.semibold))
                .frame(width: compact ? 28 : 38, height: compact ? 28 : 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .help(help ?? label)
    }
}
