// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
#if MARCO_SHOWCASE_RECORDING && DEBUG && os(tvOS) && targetEnvironment(simulator)
import AVFoundation
import UIKit

/// Test-only capture of the active UIKit window, driven by its real display clock.
@MainActor
final class SimulatorWindowRecorder: NSObject {
    static let shared = SimulatorWindowRecorder()
    private let width = 1920, height = 1080
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("marco-discover-recording")
    private var poll: Timer?
    private var link: CADisplayLink?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var startTime: CFTimeInterval?
    private var timestamps = [Double]()
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    func listen() {
        guard ProcessInfo.processInfo.environment["MARCO_RECORD_DISCOVER_WINDOW"] == "1" else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let timer = Timer(timeInterval: 0.08, target: self, selector: #selector(checkControl), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }

    @objc private func checkControl() {
        let file = directory.appendingPathComponent("control")
        guard let command = try? String(contentsOf: file, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(at: file)
        if command == "start", writer == nil {
            do { try start() } catch { writeError(error.localizedDescription) }
        } else if command == "stop" {
            poll?.invalidate()
            finish()
        }
    }

    private func start() throws {
        let url = directory.appendingPathComponent("live.mp4")
        let video = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000, AVVideoExpectedSourceFrameRateKey: 30,
                                              AVVideoAllowFrameReorderingKey: false],
        ])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        video.add(input)
        guard video.startWriting() else { throw video.error ?? NSError(domain: "WindowRecording", code: 1) }
        video.startSession(atSourceTime: .zero)
        self.writer = video
        self.input = input
        self.adaptor = adaptor
        let link = CADisplayLink(target: self, selector: #selector(acquireFrame))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func acquireFrame() {
        guard let input, input.isReadyForMoreMediaData, let adaptor, let pool = adaptor.pixelBufferPool,
              let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows).first(where: \.isKeyWindow), window.bounds.width > 0 else { return }
        let now = CACurrentMediaTime()
        var optionalBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &optionalBuffer) == kCVReturnSuccess,
              let buffer = optionalBuffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        let bitmap = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                               bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: colorSpace,
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let bitmap else {
            CVPixelBufferUnlockBaseAddress(buffer, [])
            return
        }
        bitmap.translateBy(x: 0, y: CGFloat(height))
        bitmap.scaleBy(x: CGFloat(width) / window.bounds.width, y: -CGFloat(height) / window.bounds.height)
        UIGraphicsPushContext(bitmap)
        let drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        UIGraphicsPopContext()
        CVPixelBufferUnlockBaseAddress(buffer, [])
        guard drawn else { return }
        if startTime == nil { startTime = now }
        let seconds = now - (startTime ?? now)
        if adaptor.append(buffer, withPresentationTime: CMTime(seconds: seconds, preferredTimescale: 60_000)) {
            timestamps.append(seconds)
            if timestamps.count == 1 { try? Data().write(to: directory.appendingPathComponent("started")) }
        }
    }

    private func finish() {
        link?.invalidate()
        guard let writer, let input, let last = timestamps.last else {
            writeError("No live window frames were captured.")
            return
        }
        writer.endSession(atSourceTime: CMTime(seconds: last + 1 / 30, preferredTimescale: 60_000))
        input.markAsFinished()
        Task {
            await writer.finishWriting()
            guard writer.status == .completed else {
                writeError(writer.error?.localizedDescription ?? "Window writer did not finish.")
                return
            }
            try? JSONEncoder().encode(timestamps).write(to: directory.appendingPathComponent("timestamps.json"), options: .atomic)
        }
    }

    private func writeError(_ message: String) {
        try? Data(message.utf8).write(to: directory.appendingPathComponent("error"))
    }
}
#endif
