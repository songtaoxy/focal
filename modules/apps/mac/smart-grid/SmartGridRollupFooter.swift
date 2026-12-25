#if os(macOS)
import AppKit
import FocalCore
import FocalDesign

/// Pure AppKit leaf-only rollup footer displaying monospaced-digit effort sums and completion ring.
@MainActor
final class SmartGridRollupFooter: NSView {
    static let defaultHeight: CGFloat = 34

    private let topHairline = CALayer()
    private let ringView = SmartGridMiniRingView()
    private let summaryLabel = NSTextField(labelWithString: "")
    private let estLabel = NSTextField(labelWithString: "")
    private let actLabel = NSTextField(labelWithString: "")
    private let totalLabel = NSTextField(labelWithString: "")

    private var lastSignature: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(topHairline)
        setupLayout()
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Unsupported") }

    func update(
        rollup: TaskGroupRollup?,
        isSearchActive: Bool,
        searchCount: Int
    ) {
        let sig: String
        if isSearchActive {
            sig = "search:\(searchCount)"
        } else if let r = rollup {
            let wSum = String(format: "%.2f", r.weightedProgressWeightSum)
            sig = "r:\(r.totalCount):\(r.leafCount):\(r.doneLeafCount):\(r.activeLeafCount):\(r.weightedProgress):\(wSum):\(r.estimatedMinutesSum):\(r.actualMinutesSum)"
        } else {
            sig = "empty"
        }
        guard sig != lastSignature else { return }
        lastSignature = sig

        if isSearchActive {
            ringView.setProgress(0)
            summaryLabel.stringValue = "搜索命中 \(searchCount) 条"
            estLabel.stringValue = "预估 —"
            actLabel.stringValue = "实际 —"
            totalLabel.stringValue = "FTS"
            return
        }

        guard let r = rollup else {
            ringView.setProgress(0)
            summaryLabel.stringValue = "叶子 0/0"
            estLabel.stringValue = "预估 0m"
            actLabel.stringValue = "实际 0m"
            totalLabel.stringValue = "总计 0"
            return
        }

        let percent = r.activeLeafCount > 0 ? min(100, max(0, r.weightedProgress)) : 0
        let ratio = CGFloat(percent) / 100.0
        ringView.setProgress(ratio)
        let leafSuffix = r.leafCount > r.activeLeafCount ? " (共\(r.leafCount))" : ""
        summaryLabel.stringValue = "叶子完成 \(r.doneLeafCount)/\(r.activeLeafCount)\(leafSuffix) · 加权 \(percent)%"
        estLabel.stringValue = "预估 \(FocalDurationFormatter.format(minutes: r.estimatedMinutesSum))"
        actLabel.stringValue = "实际 \(FocalDurationFormatter.format(minutes: r.actualMinutesSum))"
        totalLabel.stringValue = "总计 \(r.totalCount)"
    }

    override func layout() {
        super.layout()
        topHairline.frame = CGRect(
            x: 0,
            y: bounds.height - FocalSurfaceTokens.darkTopHairlineWidth,
            width: bounds.width,
            height: FocalSurfaceTokens.darkTopHairlineWidth
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func setupLayout() {
        let monoFont = NSFont.monospacedDigitSystemFont(
            ofSize: FocalTypography.numericCaptionMetric.pointSize,
            weight: .medium
        )
        let secondaryMono = NSFont.monospacedDigitSystemFont(
            ofSize: FocalTypography.numericCaptionMetric.pointSize,
            weight: .regular
        )
        for label in [summaryLabel, estLabel, actLabel, totalLabel] {
            label.font = label === summaryLabel ? monoFont : secondaryMono
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingTail
        }

        let leftStack = NSStackView(views: [ringView, summaryLabel])
        leftStack.orientation = .horizontal
        leftStack.spacing = 8
        leftStack.alignment = .centerY
        leftStack.translatesAutoresizingMaskIntoConstraints = false

        let rightStack = NSStackView(views: [estLabel, actLabel, totalLabel])
        rightStack.orientation = .horizontal
        rightStack.spacing = 14
        rightStack.alignment = .centerY
        rightStack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(leftStack)
        addSubview(rightStack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.defaultHeight),
            ringView.widthAnchor.constraint(equalToConstant: 16),
            ringView.heightAnchor.constraint(equalToConstant: 16),
            leftStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            leftStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            rightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            rightStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            rightStack.leadingAnchor.constraint(greaterThanOrEqualTo: leftStack.trailingAnchor, constant: 12),
        ])
    }

    private func updateColors() {
        layer?.backgroundColor = SmartGridPalette.cgColor(FocalColorPalette.tier1Surface, for: effectiveAppearance)
        topHairline.backgroundColor = SmartGridPalette.cgColor(FocalColorPalette.subtleBorder, for: effectiveAppearance)
        summaryLabel.textColor = SmartGridPalette.nsColor(FocalColorPalette.primaryText)
        estLabel.textColor = SmartGridPalette.nsColor(FocalColorPalette.secondaryText)
        actLabel.textColor = SmartGridPalette.nsColor(FocalColorPalette.accent)
        totalLabel.textColor = SmartGridPalette.nsColor(FocalColorPalette.tertiaryText)
        ringView.refreshColors(for: effectiveAppearance)
    }
}

@MainActor
private final class SmartGridMiniRingView: NSView {
    private let trackLayer = CAShapeLayer()
    private let progressLayer = CAShapeLayer()
    private var progress: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        trackLayer.fillColor = nil
        trackLayer.lineWidth = 2.0
        progressLayer.fillColor = nil
        progressLayer.lineWidth = 2.0
        progressLayer.lineCap = .round
        progressLayer.strokeEnd = 0
        layer?.addSublayer(trackLayer)
        layer?.addSublayer(progressLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Unsupported") }

    func setProgress(_ value: CGFloat) {
        progress = max(0, min(1, value))
        progressLayer.strokeEnd = progress
    }

    func refreshColors(for appearance: NSAppearance) {
        trackLayer.strokeColor = SmartGridPalette.cgColor(FocalColorPalette.subtleBorder, for: appearance, alphaScale: 1.6)
        progressLayer.strokeColor = SmartGridPalette.cgColor(FocalColorPalette.statusDone, for: appearance)
    }

    override func layout() {
        super.layout()
        let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        let path = CGMutablePath()
        path.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: -.pi * 1.5, clockwise: true)
        trackLayer.path = path
        progressLayer.path = path
    }
}
#endif
