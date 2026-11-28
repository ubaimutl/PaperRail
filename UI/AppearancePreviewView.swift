import SwiftUI

struct AppearancePreviewView: View {
    @ObservedObject var model: PaperRailModel
    @State private var focusedIndex: Int = 1

    private let titles = ["Browser", "Editor", "Terminal"]
    private let widths: [CGFloat] = [0.42, 0.48, 0.40]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Live Preview")
                    .font(.headline)
                Spacer()
                Text("Click a window to preview smooth scroll & indicator")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            GeometryReader { geo in
                let scale: CGFloat = 0.24
                let topG = max(3, CGFloat(model.outerGapTop) * scale)
                let botG = max(3, CGFloat(model.outerGapBottom) * scale)
                let leftG = max(3, CGFloat(model.outerGapLeft) * scale)
                let rightG = max(3, CGFloat(model.outerGapRight) * scale)
                let innerG = max(2, CGFloat(model.innerGap) * scale)
                let peek = max(2, CGFloat(model.edgeSpacing) * scale * 2.0)

                let canvasW = max(120, geo.size.width - leftG - rightG)
                let canvasH = max(80, geo.size.height - topG - botG - 14)

                let w0 = canvasW * widths[0]
                let w1 = canvasW * widths[1]
                let w2 = canvasW * widths[2]
                let ws = [w0, w1, w2]
                let xs: [CGFloat] = [0, w0 + innerG, w0 + innerG + w1 + innerG]
                let totalW = xs[2] + w2

                let rawViewport: CGFloat = {
                    let center = xs[focusedIndex] + ws[focusedIndex] * 0.5 - canvasW * 0.5
                    return max(0, min(max(0, totalW - canvasW), center))
                }()

                ZStack(alignment: .topLeading) {

                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.12, green: 0.16, blue: 0.26),
                                         Color(red: 0.19, green: 0.22, blue: 0.34)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                    Rectangle()
                        .fill(Color.black.opacity(0.32))
                        .frame(height: 14)
                        .overlay(
                            HStack(spacing: 6) {
                                Circle().fill(Color.white.opacity(0.75)).frame(width: 4, height: 4)
                                RoundedRectangle(cornerRadius: 1).fill(Color.white.opacity(0.55)).frame(width: 24, height: 3)
                                Spacer()
                                RoundedRectangle(cornerRadius: 1).fill(Color.white.opacity(0.55)).frame(width: 18, height: 3)
                            }
                            .padding(.horizontal, 8)
                        )

                    ForEach(0..<3, id: \.self) { idx in
                        let logicalX = leftG + xs[idx] - rawViewport
                        let clampedX = max(peek - ws[idx], min(geo.size.width - peek, logicalX))
                        let winY = 14 + topG
                        let isFocused = (idx == focusedIndex)

                        miniWindow(title: titles[idx], focused: isFocused, width: ws[idx], height: canvasH)
                            .position(x: clampedX + ws[idx] * 0.5, y: winY + canvasH * 0.5)
                            .zIndex(isFocused ? 5 : Double(idx))
                            .onTapGesture {
                                withAnimation(previewAnimation) {
                                    focusedIndex = idx
                                }
                            }

                        if isFocused && model.indicatorStyle != .none {
                            focusIndicatorOverlay(winX: clampedX, winY: winY, winW: ws[idx], winH: canvasH)
                                .zIndex(10)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.15), lineWidth: 1)
                )
            }
            .frame(height: 165)
        }
    }

    private var previewAnimation: Animation {
        if !model.animationsEnabled || model.reducedMotion {
            return .linear(duration: 0.01)
        }
        let dur = max(0.06, model.animationDuration / max(0.25, model.animationSpeed))
        switch model.animationStyle {
        case .spring:
            let zeta = min(1.5, max(0.35, model.springDamping / (2.0 * sqrt(max(1.0, model.springStiffness)))))
            return .spring(response: max(0.12, 0.35 / max(0.25, model.animationSpeed)), dampingFraction: zeta)
        case .easeOutCubic:
            return .timingCurve(0.215, 0.61, 0.355, 1.0, duration: dur)
        case .easeOutExpo:
            return .timingCurve(0.16, 1.0, 0.3, 1.0, duration: dur)
        case .easeInOut:
            return .easeInOut(duration: dur)
        case .easeOutBack:
            return .timingCurve(0.34, 1.45, 0.64, 1.0, duration: dur)
        case .linear:
            return .linear(duration: dur)
        @unknown default:
            return .easeOut(duration: dur)
        }
    }

    @ViewBuilder
    private func miniWindow(title: String, focused: Bool, width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(focused ? Color(nsColor: .windowBackgroundColor) : Color(nsColor: .windowBackgroundColor).opacity(0.82))
            .frame(width: width, height: height)
            .shadow(color: Color.black.opacity(focused ? 0.35 : 0.18), radius: focused ? 6 : 2, y: 2)
            .overlay(
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        Circle().fill(focused ? Color.red.opacity(0.85) : Color.gray.opacity(0.4)).frame(width: 5, height: 5)
                        Circle().fill(focused ? Color.yellow.opacity(0.85) : Color.gray.opacity(0.4)).frame(width: 5, height: 5)
                        Circle().fill(focused ? Color.green.opacity(0.85) : Color.gray.opacity(0.4)).frame(width: 5, height: 5)
                        Text(title)
                            .font(.system(size: 9, weight: focused ? .semibold : .regular))
                            .foregroundColor(focused ? .primary : .secondary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 16)
                    Divider()
                    Spacer()
                }
            )
    }

    @ViewBuilder
    private func focusIndicatorOverlay(winX: CGFloat, winY: CGFloat, winW: CGFloat, winH: CGFloat) -> some View {
        let color = model.indicatorColor.opacity(model.indicatorOpacity)
        let thick = max(1.5, CGFloat(model.indicatorThickness) * 0.75)
        let offset = CGFloat(model.indicatorOffset) * 0.65

        switch model.indicatorStyle {
        case .dot:
            let d = max(5, thick * 2.0)
            Circle()
                .fill(color)
                .frame(width: d, height: d)
                .position(x: winX + winW * 0.5, y: winY - offset - d * 0.5)
        case .pill:
            let pw = min(winW * 0.6, max(16, CGFloat(model.indicatorWidth) * 0.7))
            Capsule()
                .fill(color)
                .frame(width: pw, height: thick)
                .position(x: winX + winW * 0.5, y: winY - offset - thick * 0.5)
        case .topEdge:
            let inset = min(winW * 0.12, CGFloat(model.indicatorCornerRadius) * 0.5)
            Capsule()
                .fill(color)
                .frame(width: max(16, winW - inset * 2), height: thick)
                .position(x: winX + winW * 0.5, y: winY + 1)
        case .roundedOutline:
            let cr = max(2, min(14, CGFloat(model.indicatorCornerRadius) * 0.65))
            RoundedRectangle(cornerRadius: cr, style: .continuous)
                .stroke(color, lineWidth: thick)
                .frame(width: winW + thick, height: winH + thick)
                .position(x: winX + winW * 0.5, y: winY + winH * 0.5)
        case .none:
            EmptyView()
        @unknown default:
            EmptyView()
        }
    }
}
