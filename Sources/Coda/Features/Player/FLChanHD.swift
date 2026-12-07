import Foundation

#if os(iOS)
import Accelerate
import AVFoundation
import SpriteKit
import SwiftUI
import UIKit
#endif

struct FLChanRMSBeatGate {
    private var average: Float = 0
    private var previous: Float = 0
    private var lastBeat: TimeInterval = -.infinity
    private var isPrimed = false

    mutating func process(rms: Float, threshold: Float, at time: TimeInterval) -> Bool {
        guard rms.isFinite, rms >= 0, time.isFinite else { return false }
        guard isPrimed else {
            average = rms
            previous = rms
            isPrimed = true
            return false
        }

        let multiplier = min(max(threshold, 1.05), 2.5)
        let rising = rms > previous * 1.04 || rms - previous > 0.003
        let isBeat = rms > max(0.002, average * multiplier)
            && rising
            && time - lastBeat >= 0.16

        if isBeat { lastBeat = time }
        let smoothing: Float = rms > average ? 0.06 : 0.012
        average += (rms - average) * smoothing
        previous = rms
        return isBeat
    }

    mutating func reset() {
        average = 0
        previous = 0
        lastBeat = -.infinity
        isPrimed = false
    }
}

#if os(iOS)
private final class FLChanSampleSlot: @unchecked Sendable {
    static let capacity = 8192
    let samples = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
    var count = 0
    var isBusy = false

    deinit { samples.deallocate() }
}

final class FLChanBeatAnalyzer: @unchecked Sendable {
    static let shared = FLChanBeatAnalyzer()

    private let configurationLock = NSLock()
    private var enabled = false
    private var threshold: Float = 1.35
    private let slotLock = NSLock()
    private let slots = (0..<4).map { _ in FLChanSampleSlot() }
    private let analysisQueue = DispatchQueue(
        label: "app.coda.flchan-audio-analysis",
        qos: .userInitiated
    )
    private let beatLock = NSLock()
    private var pendingBeats = 0
    private var gate = FLChanRMSBeatGate()

    private init() {}

    func configure(enabled: Bool, threshold: Double) {
        configurationLock.lock()
        self.enabled = enabled
        self.threshold = Float(min(max(threshold, 1.05), 2.5))
        configurationLock.unlock()

        if !enabled {
            analysisQueue.async { [weak self] in
                guard let self else { return }
                self.gate.reset()
                self.beatLock.lock()
                self.pendingBeats = 0
                self.beatLock.unlock()
            }
        }
    }

    /// Copies only PCM samples on the render callback; RMS and beat detection
    /// run on the dedicated analysis queue.
    func ingest(_ buffer: AVAudioPCMBuffer) {
        guard configurationLock.try() else { return }
        let shouldAnalyze = enabled
        configurationLock.unlock()
        guard shouldAnalyze, buffer.format.commonFormat == .pcmFormatFloat32 else { return }
        guard slotLock.try() else { return }
        guard let slot = slots.first(where: { !$0.isBusy }) else {
            slotLock.unlock()
            return
        }
        slot.isBusy = true
        slot.count = Self.copySamples(from: buffer, into: slot.samples, capacity: FLChanSampleSlot.capacity)
        let sampleCount = slot.count
        slotLock.unlock()

        guard sampleCount > 0 else {
            release(slot)
            return
        }
        analysisQueue.async { [weak self, slot] in
            guard let self else { return }
            defer { self.release(slot) }
            guard self.isEnabled else { return }
            let rms = Self.rms(slot.samples, count: sampleCount)
            let currentThreshold = self.currentThreshold
            if self.gate.process(
                rms: rms,
                threshold: currentThreshold,
                at: ProcessInfo.processInfo.systemUptime
            ) {
                self.beatLock.lock()
                self.pendingBeats = min(self.pendingBeats + 1, 64)
                self.beatLock.unlock()
            }
        }
    }

    func takeBeats() -> Int {
        beatLock.lock()
        defer { beatLock.unlock() }
        let beats = pendingBeats
        pendingBeats = 0
        return beats
    }

    private var currentThreshold: Float {
        configurationLock.lock()
        defer { configurationLock.unlock() }
        return threshold
    }

    private var isEnabled: Bool {
        configurationLock.lock()
        defer { configurationLock.unlock() }
        return enabled
    }

    private func release(_ slot: FLChanSampleSlot) {
        slotLock.lock()
        slot.count = 0
        slot.isBusy = false
        slotLock.unlock()
    }

    private static func copySamples(
        from buffer: AVAudioPCMBuffer,
        into destination: UnsafeMutablePointer<Float>,
        capacity: Int
    ) -> Int {
        let audioBuffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        var written = 0
        for audioBuffer in audioBuffers {
            guard let data = audioBuffer.mData else { continue }
            let count = min(
                Int(audioBuffer.mDataByteSize) / MemoryLayout<Float>.size,
                capacity - written
            )
            guard count > 0 else { break }
            let samples = data.bindMemory(to: Float.self, capacity: count)
            for index in 0..<count {
                destination[written + index] = samples[index]
            }
            written += count
            if written == capacity { break }
        }
        return written
    }

    private static func rms(_ samples: UnsafePointer<Float>, count: Int) -> Float {
        var sumSquares: Float = 0
        vDSP_svesq(samples, 1, &sumSquares, vDSP_Length(count))
        return sqrtf(sumSquares / Float(count))
    }
}

private enum FLChanResourceError: LocalizedError {
    case missingSpriteSheet
    case missingActionList
    case emptyActionList

    var errorDescription: String? {
        switch self {
        case .missingSpriteSheet: String(localized: "找不到 FLChan_HD 动画图片")
        case .missingActionList: String(localized: "找不到 FLChan_HD 动作列表")
        case .emptyActionList: String(localized: "FLChan_HD 动作列表为空")
        }
    }
}

private final class FLChanSpriteScene: SKScene {
    let actionNames: [String]
    private let sheet: SKTexture
    private let heldActionIndex: Int
    private var character: SKSpriteNode?
    private var selectedActionIndex = 0
    private var frameIndex = 0
    private var zoom: CGFloat = 1
    private var dragStart: CGPoint?
    private var isHolding = false

    init(sheet: SKTexture, actionNames: [String]) {
        self.sheet = sheet
        self.actionNames = actionNames
        heldActionIndex = actionNames.firstIndex { $0.caseInsensitiveCompare("Held") == .orderedSame }
            ?? max(0, actionNames.count - 1)
        super.init(size: CGSize(width: 220, height: 256))
        scaleMode = .resizeFill
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { return nil }

    override func didMove(to view: SKView) {
        view.allowsTransparency = true
        view.backgroundColor = .clear
        view.isOpaque = false
        if character == nil {
            sheet.filteringMode = .nearest
            let sprite = SKSpriteNode(texture: texture(row: selectedActionIndex, column: frameIndex))
            sprite.zPosition = 1
            addChild(sprite)
            character = sprite
            layoutCharacter()
        }
    }

    override func didChangeSize(_ oldSize: CGSize) {
        layoutCharacter()
    }

    override func update(_ currentTime: TimeInterval) {
        let beatCount = FLChanBeatAnalyzer.shared.takeBeats()
        guard beatCount > 0 else { return }
        frameIndex = (frameIndex + beatCount) % 8
        updateTexture()
    }

    func selectAction(_ index: Int) {
        guard actionNames.indices.contains(index) else { return }
        selectedActionIndex = index
        frameIndex = 0
        updateTexture()
    }

    func setZoom(_ zoom: CGFloat) {
        self.zoom = min(max(zoom, 0.55), 1.8)
        layoutCharacter()
    }

    func containsCharacter(atViewPoint point: CGPoint) -> Bool {
        guard let character else { return false }
        return character.contains(convertPoint(fromView: point))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let character else { return }
        let point = touch.location(in: self)
        guard character.contains(point) else { return }
        dragStart = point
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let dragStart, let touch = touches.first else { return }
        let point = touch.location(in: self)
        let distance = hypot(Double(point.x - dragStart.x), Double(point.y - dragStart.y))
        guard distance >= 8 else { return }
        isHolding = true
        updateTexture()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishDrag()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishDrag()
    }

    private func finishDrag() {
        dragStart = nil
        isHolding = false
        updateTexture()
    }

    private func layoutCharacter() {
        guard let character, size.width > 0, size.height > 0 else { return }
        let sheetSize = sheet.size()
        let cellAspect = (sheetSize.width / 8) / (sheetSize.height / CGFloat(actionNames.count))
        let fitWidth = min(size.width * 0.82, size.height * 0.72 * cellAspect)
        character.size = CGSize(width: fitWidth, height: fitWidth / cellAspect)
        character.setScale(zoom)
        character.position = CGPoint(x: size.width / 2, y: size.height * 0.56)
    }

    private func updateTexture() {
        character?.texture = texture(
            row: isHolding ? heldActionIndex : selectedActionIndex,
            column: frameIndex
        )
    }

    private func texture(row: Int, column: Int) -> SKTexture {
        let rowHeight = 1 / CGFloat(actionNames.count)
        let rect = CGRect(
            x: CGFloat(column) / 8,
            y: 1 - CGFloat(row + 1) * rowHeight,
            width: 1 / 8,
            height: rowHeight
        )
        return SKTexture(rect: rect, in: sheet)
    }

    static func loadScene() throws -> FLChanSpriteScene {
        let directory = "Features/Player/FLChan_HD"
        guard let imageURL = Bundle.module.url(
            forResource: "Dance_Large",
            withExtension: "png",
            subdirectory: directory
        ) else { throw FLChanResourceError.missingSpriteSheet }
        guard let textURL = Bundle.module.url(
            forResource: "Dance_Large",
            withExtension: "txt",
            subdirectory: directory
        ) else { throw FLChanResourceError.missingActionList }

        let rawActions = try String(contentsOf: textURL, encoding: .utf8)
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        let actionNames = rawActions
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !actionNames.isEmpty else { throw FLChanResourceError.emptyActionList }
        guard let image = UIImage(contentsOfFile: imageURL.path) else {
            throw FLChanResourceError.missingSpriteSheet
        }
        return FLChanSpriteScene(sheet: SKTexture(image: image), actionNames: actionNames)
    }
}

struct FLChanDanceView: View {
    let threshold: Double
    let isPlaying: Bool
    @State private var scene: FLChanSpriteScene?
    @State private var resourceError: String?
    @State private var selectedActionIndex = 0
    @State private var zoom: CGFloat = 1

    init(threshold: Double, isPlaying: Bool) {
        self.threshold = threshold
        self.isPlaying = isPlaying
        do {
            let scene = try FLChanSpriteScene.loadScene()
            _scene = State(initialValue: scene)
            _resourceError = State(initialValue: nil)
        } catch {
            _scene = State(initialValue: nil)
            _resourceError = State(initialValue: error.localizedDescription)
        }
    }

    var body: some View {
        Group {
            if let scene {
                ZStack(alignment: .bottom) {
                    FLChanSKView(scene: scene)
                    controls(scene)
                }
                .onAppear { configureAnalyzer() }
                .onChange(of: threshold) { _ in configureAnalyzer() }
                .onChange(of: isPlaying) { _ in configureAnalyzer() }
                .onDisappear { configureAnalyzer(enabled: false) }
            } else {
                Text("FLChan_HD 加载失败：\(resourceError ?? "未知错误")")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(8)
                    .background(.black.opacity(0.48), in: Capsule())
            }
        }
        .background(.clear)
    }

    private func controls(_ scene: FLChanSpriteScene) -> some View {
        HStack(spacing: 8) {
            Button {
                setZoom(zoom - 0.15, in: scene)
            } label: {
                Image(systemName: "minus.circle.fill")
            }
            .accessibilityLabel("缩小角色")

            Text("\(Int((zoom * 100).rounded()))%")
                .font(.caption2.monospacedDigit())
                .frame(minWidth: 34)

            Button {
                setZoom(zoom + 0.15, in: scene)
            } label: {
                Image(systemName: "plus.circle.fill")
            }
            .accessibilityLabel("放大角色")

            Spacer(minLength: 4)

            Menu {
                ForEach(Array(scene.actionNames.enumerated()), id: \.offset) { index, name in
                    Button {
                        selectedActionIndex = index
                        scene.selectAction(index)
                    } label: {
                        if index == selectedActionIndex {
                            Label(name, systemImage: "checkmark")
                        } else {
                            Text(name)
                        }
                    }
                }
            } label: {
                Label(scene.actionNames[selectedActionIndex], systemImage: "person.fill")
                    .lineLimit(1)
            }
            .accessibilityLabel("选择角色动作")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.black.opacity(0.5), in: Capsule())
        .padding(6)
    }

    private func setZoom(_ value: CGFloat, in scene: FLChanSpriteScene) {
        zoom = min(max(value, 0.55), 1.8)
        scene.setZoom(zoom)
    }

    private func configureAnalyzer(enabled: Bool? = nil) {
        FLChanBeatAnalyzer.shared.configure(enabled: enabled ?? isPlaying, threshold: threshold)
    }
}

private struct FLChanSKView: UIViewRepresentable {
    let scene: SKScene

    func makeUIView(context: Context) -> SKView {
        let view = FLChanInteractiveSKView()
        view.allowsTransparency = true
        view.backgroundColor = .clear
        view.isOpaque = false
        view.preferredFramesPerSecond = 30
        view.presentScene(scene)
        return view
    }

    func updateUIView(_ view: SKView, context: Context) {
        if view.scene !== scene { view.presentScene(scene) }
    }
}

private final class FLChanInteractiveSKView: SKView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let scene = self.scene as? FLChanSpriteScene else { return false }
        return scene.containsCharacter(atViewPoint: point)
    }
}
#endif
