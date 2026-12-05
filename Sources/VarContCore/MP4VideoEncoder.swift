import Foundation
import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo

/// Native macOS H.264 `.mp4` video encoder backed by `AVAssetWriter` and `CVPixelBufferPool`.
/// Uses flipped top-left logical coordinates matching VarCont's publication PDF/PNG figure renderers.
public enum MP4VideoEncoder {

    /// Encode `frameCount` frames into an H.264 `.mp4` file at `url`.
    /// - Parameters:
    ///   - url: Destination `.mp4` file URL (replaced if it already exists).
    ///   - logicalSize: Logical point size passed to `drawFrameFlipped`.
    ///   - scale: Retina backing scale factor (`2.0` by default). Pixel dimensions are rounded to even integers.
    ///   - fps: Nominal timescale frames per second.
    ///   - frameCount: Total number of frames (`>= 1`).
    ///   - frameRepeatCounts: Optional per-frame tick duration multipliers (`>= 1` each) so converged load steps can pause longer than intermediate inner iterations.
    ///   - holdFinalTicks: Extra ticks to hold the final frame at the end of playback.
    ///   - onProgress: Optional `(completedFrames, totalFrames)` callback.
    ///   - drawFrameFlipped: Caller draws frame `index` in a flipped CoreGraphics context of `effLogical` size.
    public static func encode(
        to url: URL,
        logicalSize: CGSize,
        scale: CGFloat = 2.0,
        fps: Int32,
        frameCount: Int,
        frameRepeatCounts: [Int]? = nil,
        holdFinalTicks: Int = 0,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil,
        drawFrameFlipped: (Int, CGContext, CGSize) -> Void
    ) throws {
        guard frameCount >= 1 else {
            throw NSError(
                domain: "MP4VideoEncoder",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Cannot encode an MP4 movie with zero frames."]
            )
        }

        let safeScale = max(1.0, scale)
        let pxW = max(64, (Int((logicalSize.width * safeScale).rounded()) / 2) * 2)
        let pxH = max(64, (Int((logicalSize.height * safeScale).rounded()) / 2) * 2)
        let effLogical = CGSize(width: CGFloat(pxW) / safeScale, height: CGFloat(pxH) / safeScale)
        let safeFPS = max(1, fps)

        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let bitRate = min(40_000_000, max(5_000_000, pxW * pxH * 6))
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: pxW,
            AVVideoHeightKey: pxH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false

        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: pxW,
            kCVPixelBufferHeightKey as String: pxH,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: pixelAttrs
        )

        guard writer.canAdd(input) else {
            throw NSError(
                domain: "MP4VideoEncoder",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "AVAssetWriter cannot accept H.264 video input."]
            )
        }
        writer.add(input)

        guard writer.startWriting() else {
            throw writer.error ?? NSError(
                domain: "MP4VideoEncoder",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "AVAssetWriter failed to start writing."]
            )
        }
        writer.startSession(atSourceTime: .zero)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        @inline(__always)
        func waitUntilReady() throws {
            let deadline = Date().addingTimeInterval(15.0)
            while !input.isReadyForMoreMediaData {
                if writer.status == .failed || writer.status == .cancelled {
                    throw writer.error ?? NSError(
                        domain: "MP4VideoEncoder",
                        code: 4,
                        userInfo: [NSLocalizedDescriptionKey: "AVAssetWriter aborted while encoding frame."]
                    )
                }
                if Date() > deadline {
                    throw NSError(
                        domain: "MP4VideoEncoder",
                        code: 5,
                        userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for MP4 encoder buffer."]
                    )
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }

        @inline(__always)
        func makePixelBuffer() throws -> CVPixelBuffer {
            var pxOpt: CVPixelBuffer? = nil
            if let pool = adaptor.pixelBufferPool {
                let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pxOpt)
                if status == kCVReturnSuccess, let pb = pxOpt {
                    return pb
                }
            }
            let fallbackAttrs = pixelAttrs as CFDictionary
            let status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                pxW,
                pxH,
                kCVPixelFormatType_32BGRA,
                fallbackAttrs,
                &pxOpt
            )
            guard status == kCVReturnSuccess, let pb = pxOpt else {
                throw NSError(
                    domain: "MP4VideoEncoder",
                    code: 6,
                    userInfo: [NSLocalizedDescriptionKey: "Failed to allocate CVPixelBuffer (\(status))."]
                )
            }
            return pb
        }

        var tickCursor: Int64 = 0

        for frameIdx in 0..<frameCount {
            let ticks = max(1, (frameRepeatCounts != nil && frameIdx < frameRepeatCounts!.count) ? frameRepeatCounts![frameIdx] : 1)
            try waitUntilReady()

            try autoreleasepool {
                let pxBuf = try makePixelBuffer()
                do {
                    CVPixelBufferLockBaseAddress(pxBuf, [])
                    defer { CVPixelBufferUnlockBaseAddress(pxBuf, []) }

                    guard let basePtr = CVPixelBufferGetBaseAddress(pxBuf) else {
                        throw NSError(
                            domain: "MP4VideoEncoder",
                            code: 7,
                            userInfo: [NSLocalizedDescriptionKey: "CVPixelBuffer base address unavailable."]
                        )
                    }
                    let bytesPerRow = CVPixelBufferGetBytesPerRow(pxBuf)
                    guard let cg = CGContext(
                        data: basePtr,
                        width: pxW,
                        height: pxH,
                        bitsPerComponent: 8,
                        bytesPerRow: bytesPerRow,
                        space: colorSpace,
                        bitmapInfo: bitmapInfo
                    ) else {
                        throw NSError(
                            domain: "MP4VideoEncoder",
                            code: 8,
                            userInfo: [NSLocalizedDescriptionKey: "Failed to create CGContext for MP4 video frame."]
                        )
                    }

                    cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                    cg.fill(CGRect(x: 0, y: 0, width: CGFloat(pxW), height: CGFloat(pxH)))

                    cg.saveGState()
                    cg.translateBy(x: 0, y: CGFloat(pxH))
                    cg.scaleBy(x: safeScale, y: -safeScale)
                    drawFrameFlipped(frameIdx, cg, effLogical)
                    cg.restoreGState()
                }

                // Buffer is now unlocked before handing off to AVAssetWriter / VideoToolbox.
                let pts = CMTime(value: tickCursor, timescale: safeFPS)
                guard adaptor.append(pxBuf, withPresentationTime: pts) else {
                    throw writer.error ?? NSError(
                        domain: "MP4VideoEncoder",
                        code: 9,
                        userInfo: [NSLocalizedDescriptionKey: "Failed to append frame \(frameIdx) to MP4 writer."]
                    )
                }
                tickCursor += Int64(ticks)

                if frameIdx == frameCount - 1 {
                    let minSingleHold = (frameCount == 1) ? max(0, Int(safeFPS) - ticks) : 0
                    let tailHoldTicks = max(minSingleHold, max(0, holdFinalTicks))
                    if tailHoldTicks > 0 || ticks > 1 {
                        try waitUntilReady()
                        let endPts = CMTime(value: tickCursor + Int64(tailHoldTicks), timescale: safeFPS)
                        guard adaptor.append(pxBuf, withPresentationTime: endPts) else {
                            throw writer.error ?? NSError(
                                domain: "MP4VideoEncoder",
                                code: 9,
                                userInfo: [NSLocalizedDescriptionKey: "Failed to append trailing hold frame to MP4 writer."]
                            )
                        }
                    }
                }
            }

            onProgress?(frameIdx + 1, frameCount)
        }

        input.markAsFinished()

        let sem = DispatchSemaphore(value: 0)
        writer.finishWriting {
            sem.signal()
        }
        sem.wait()

        if writer.status != .completed {
            throw writer.error ?? NSError(
                domain: "MP4VideoEncoder",
                code: 10,
                userInfo: [NSLocalizedDescriptionKey: "MP4 encoding did not complete (status=\(writer.status.rawValue))."]
            )
        }
    }
}
