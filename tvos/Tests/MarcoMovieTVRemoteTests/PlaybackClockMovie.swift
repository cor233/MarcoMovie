// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import AVFoundation
import XCTest

/// Generates two tiny H.264 streams in the runner's temporary directory.
/// The background identifies the line and eight black/white blocks encode the
/// presentation timestamp in seconds, observable on the decoded screen.
enum PlaybackClockMovie {
    static func write(to url: URL, alternate: Bool) async throws {
        let width = 320, height = 180
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 2],
        ])
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw try XCTUnwrap(writer.error) }
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adapter.pixelBufferPool)
        let deadline = Date().addingTimeInterval(60)
        for second in 0..<180 {
            while !input.isReadyForMoreMediaData {
                if let error = writer.error { throw error }
                guard Date() < deadline else { throw NSError(domain: "PlaybackClockMovie.timeout", code: 1) }
                try await Task.sleep(nanoseconds: 3_000_000)
            }
            var buffer: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer), kCVReturnSuccess)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            let base = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt32.self)
            let stride = CVPixelBufferGetBytesPerRow(pixels) / 4
            for y in 0..<height {
                for x in 0..<width {
                    let pixel: UInt32
                    if (72..<108).contains(y) {
                        pixel = (second & (1 << (x / 40))) != 0 ? 0xffffffff : 0xff000000
                    } else {
                        // BGRA in little-endian memory, sampled far from the transport controls.
                        pixel = alternate ? 0xffaa28aa : 0xff108888
                    }
                    base[y * stride + x] = pixel
                }
            }
            CVPixelBufferUnlockBaseAddress(pixels, [])
            guard adapter.append(pixels, withPresentationTime: CMTime(value: Int64(second), timescale: 1)) else {
                throw try XCTUnwrap(writer.error)
            }
        }
        writer.endSession(atSourceTime: CMTime(value: 180, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }
}
