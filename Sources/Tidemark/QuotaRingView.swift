//
//  QuotaRingView.swift
//  Tidemark
//
//  Created by OpenAI Codex on behalf of Samuel He on 2026/11/3.
//

import AppKit
import TidemarkData

/// A compact quota gauge in the selected percentage style.
///
/// Unknown readings show only a centered dash, with no progress stroke.
final class QuotaRingView: NSView {
    private let progressValue: Double?
    private let evenPaceValue: Double?

    init(remaining: Double?, evenPaceRemaining: Double?, style: QuotaPercentageStyle) {
        let percentage = style.value(remaining: remaining)
        self.progressValue = percentage
        self.evenPaceValue = style.value(remaining: evenPaceRemaining)
        super.init(frame: .zero)

        let value = CompanionLabel(
            percentage.map(QuotaText.percent) ?? "—", size: 11, weight: .medium,
            color: remaining == nil ? .secondaryLabelColor : .labelColor, monospacedDigits: true)
        // Keep the upper corners of wide labels clear of the tick.
        if value.intrinsicContentSize.width > 28 {
            value.font = .systemFont(ofSize: 11, weight: .medium, width: .condensed)
        }
        let labels = NSStackView(views: [value])
        if percentage != nil {
            let unit = CompanionLabel(
                style == .remaining ? String(localized: "left") : String(localized: "used"),
                size: 8, color: .secondaryLabelColor)
            labels.addArrangedSubview(unit)
        }
        labels.orientation = .vertical
        labels.alignment = .centerX
        labels.spacing = 0
        labels.translatesAutoresizingMaskIntoConstraints = false
        addSubview(labels)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 44),
            heightAnchor.constraint(equalToConstant: 44),
            labels.centerXAnchor.constraint(equalTo: centerXAnchor),
            labels.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let rect = bounds.insetBy(dx: 2.75, dy: 2.75)
        if let evenPaceValue {
            drawPaceTick(at: evenPaceValue, center: center, radius: rect.width / 2)
        }
        let track = NSBezierPath(ovalIn: rect)
        track.lineWidth = 2.5
        NSColor.labelColor.withAlphaComponent(0.08).setStroke()
        track.stroke()

        guard let percentage = progressValue, percentage > 0 else { return }
        let progress = NSBezierPath()
        progress.lineWidth = 2.5
        progress.lineCapStyle = .round
        if percentage >= 100 {
            progress.appendOval(in: rect)
        } else {
            progress.appendArc(
                withCenter: center, radius: rect.width / 2,
                startAngle: 90, endAngle: 90 - 360 * percentage / 100, clockwise: true)
        }
        NSColor.controlAccentColor.setStroke()
        progress.stroke()
    }

    /// Leave a narrow gap on both sides of the tick so the glass shows through even on a full ring.
    private func drawPaceTick(at percentage: Double, center: NSPoint, radius: CGFloat) {
        var transform = AffineTransform(translationByX: center.x, byY: center.y)
        transform.rotate(byDegrees: -360 * percentage / 100)
        let rect = NSRect(x: -0.75, y: radius - 2.75, width: 1.5, height: 5.5)
        let tick = NSBezierPath(roundedRect: rect, xRadius: 0.75, yRadius: 0.75)
        tick.transform(using: transform)
        NSColor.labelColor.setFill()
        tick.fill()

        let clip = NSBezierPath(rect: rect.insetBy(dx: -1, dy: 0))
        clip.transform(using: transform)
        clip.appendRect(bounds)
        clip.windingRule = .evenOdd
        clip.addClip()
    }
}
