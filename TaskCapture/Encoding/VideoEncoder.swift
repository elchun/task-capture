//
//  VideoEncoder.swift
//  Adapted from Stray Scanner (Kenneth Blomqvist, MIT).
//
//  Writes ARKit's captured image buffers to an HEVC rgb.mp4. Presentation times are the ARKit
//  timestamps relative to the first frame, so playback speed is correct even when frames are
//  dropped. Frame N of the video is row N of odometry.csv.
//

import AVFoundation
import Foundation

final class VideoEncoder {
    enum Status { case allGood, error }

    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var firstTimestamp: TimeInterval?
    private var lastPTS: CMTime = .negativeInfinity
    let filePath: URL
    private(set) var status: Status = .allGood

    init(file: URL, width: CGFloat, height: CGFloat) {
        self.filePath = file
        do {
            let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            input.mediaTimeScale = 600
            input.performsMultiPassEncodingIfSupported = false
            guard writer.canAdd(input) else {
                status = .error
                return
            }
            writer.add(input)
            writer.startWriting()
            writer.startSession(atSourceTime: .zero)
            self.writer = writer
            self.input = input
            self.adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        } catch {
            print("Creating AVAssetWriter failed: \(error)")
            status = .error
        }
    }

    /// Appends one frame. The caller only writes the matching depth/odometry rows when this
    /// returns true, which keeps the video and the per-frame files in lockstep.
    func add(buffer: CVPixelBuffer, timestamp: TimeInterval) -> Bool {
        guard let input, let adaptor else { return false }
        let start = firstTimestamp ?? timestamp
        firstTimestamp = start
        let pts = CMTime(seconds: timestamp - start, preferredTimescale: 600)
        guard pts > lastPTS else { return false }
        while !input.isReadyForMoreMediaData {
            Thread.sleep(forTimeInterval: 0.005)
        }
        if adaptor.append(buffer, withPresentationTime: pts) {
            lastPTS = pts
            return true
        }
        print("Pixel buffer could not be appended: \(writer?.error?.localizedDescription ?? "?")")
        status = .error
        return false
    }

    /// Blocks until rgb.mp4 is finalized. Call off the main thread.
    func finish() {
        guard let writer, let input else { return }
        if writer.status == .failed {
            print("Video writer failed: \(writer.error?.localizedDescription ?? "?")")
            status = .error
            return
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed {
            status = .error
        }
        self.writer = nil
        self.input = nil
        self.adaptor = nil
    }
}
