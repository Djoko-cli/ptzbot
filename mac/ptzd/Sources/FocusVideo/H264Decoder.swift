import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// Une image décodée (4:2:0 bi-planaire) : seul le plan de luminance sert à la netteté.
public struct DecodedFrame: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer

    public var width: Int { CVPixelBufferGetWidthOfPlane(pixelBuffer, 0) }
    public var height: Int { CVPixelBufferGetHeightOfPlane(pixelBuffer, 0) }

    /// Le plan Y (adresse, largeur, hauteur, octets par ligne), verrouillé en lecture le temps de `body`.
    public func withLuma<R>(_ body: (UnsafeRawBufferPointer, Int, Int, Int) -> R) -> R {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let width = width
        let height = height
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else {
            return body(UnsafeRawBufferPointer(start: nil, count: 0), 0, 0, 0)
        }
        return body(UnsafeRawBufferPointer(start: base, count: bytesPerRow * height), width, height, bytesPerRow)
    }
}

public enum H264DecoderError: Error, Equatable, Sendable {
    case invalidParameters(Int32)
    case sessionFailed(Int32)
    case decodeFailed(Int32)
}

/// Décodeur H.264 (VideoToolbox) en sortie `420YpCbCr8BiPlanarVideoRange`. Les images arrivent par `onFrame`, sur un
/// fil de VideoToolbox, dans l'ordre (le flux n'a pas d'images B). Type non isolé : ni fil principal ni acteur, pour
/// que les rappels de VideoToolbox n'y rencontrent aucune isolation à vérifier.
public final class H264Decoder: @unchecked Sendable {
    public let parameters: FMP4Parameters
    private let formatDescription: CMVideoFormatDescription
    private let onFrame: @Sendable (DecodedFrame) -> Void
    private let lock = NSLock()
    private var activeSession: VTDecompressionSession?

    private var session: VTDecompressionSession? {
        lock.lock()
        defer { lock.unlock() }
        return activeSession
    }

    public init(parameters: FMP4Parameters, onFrame: @escaping @Sendable (DecodedFrame) -> Void) throws {
        guard !parameters.sps.isEmpty, !parameters.pps.isEmpty,
              !parameters.sps.contains(where: \.isEmpty), !parameters.pps.contains(where: \.isEmpty) else {
            throw H264DecoderError.invalidParameters(-1)
        }
        self.parameters = parameters
        self.onFrame = onFrame

        let sets = parameters.sps + parameters.pps
        let storage = sets.flatMap { [UInt8]($0) }
        var offsets: [Int] = []
        var running = 0
        for set in sets {
            offsets.append(running)
            running += set.count
        }
        let sizes = sets.map(\.count)
        var description: CMVideoFormatDescription?
        let status = storage.withUnsafeBufferPointer { base -> OSStatus in
            guard let start = base.baseAddress else { return -1 }
            let pointers = offsets.map { start + $0 }
            return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers, parameterSetSizes: sizes,
                nalUnitHeaderLength: Int32(parameters.nalLengthSize), formatDescriptionOut: &description
            )
        }
        guard status == noErr, let description else { throw H264DecoderError.invalidParameters(status) }
        self.formatDescription = description

        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ]
        var created: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: nil, formatDescription: description, decoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary, outputCallback: nil, decompressionSessionOut: &created
        )
        guard createStatus == noErr, let created else { throw H264DecoderError.sessionFailed(createStatus) }
        activeSession = created
    }

    deinit {
        invalidate()
    }

    public func decode(_ sample: FMP4Sample) throws {
        guard let session else { throw H264DecoderError.sessionFailed(kVTInvalidSessionErr) }
        let count = sample.data.count
        guard count > 0 else { return }
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: count, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        guard status == noErr, let block else { throw H264DecoderError.decodeFailed(status) }
        status = sample.data.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(
                with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: count
            )
        }
        guard status == noErr else { throw H264DecoderError.decodeFailed(status) }

        var buffer: CMSampleBuffer?
        var size = count
        status = CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: formatDescription, sampleCount: 1,
            sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size,
            sampleBufferOut: &buffer
        )
        guard status == noErr, let buffer else { throw H264DecoderError.decodeFailed(status) }

        let deliver = onFrame
        status = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: buffer, flags: [._EnableAsynchronousDecompression], infoFlagsOut: nil
        ) { status, _, image, _, _ in
            guard status == noErr, let image else { return }
            deliver(DecodedFrame(pixelBuffer: image))
        }
        guard status == noErr else { throw H264DecoderError.decodeFailed(status) }
    }

    /// Attend les images encore en vol.
    public func finish() {
        guard let session else { return }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
    }

    public func invalidate() {
        lock.lock()
        let taken = activeSession
        activeSession = nil
        lock.unlock()
        if let taken {
            VTDecompressionSessionInvalidate(taken)
        }
    }
}
