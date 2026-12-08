import Foundation

/// Errors thrown while encoding or decoding `.vc` VarCont project archives.
public enum VarContProjectError: LocalizedError, Sendable, Equatable {
    case invalidMagic
    case unsupportedVersion(UInt32)
    case decompressionFailed
    case corruptPayload(String)
    case modelReconstructionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidMagic:
            return "The selected file is not a valid VarCont (.vc) project archive."
        case .unsupportedVersion(let ver):
            return "Unsupported VarCont project archive format version (\(ver)). Please update VarCont."
        case .decompressionFailed:
            return "Failed to decompress the VarCont (.vc) project archive."
        case .corruptPayload(let reason):
            return "Corrupt VarCont (.vc) project data: \(reason)"
        case .modelReconstructionFailed(let reason):
            return "Could not reconstruct the variational model: \(reason)"
        }
    }
}

/// Bit-exact little-endian IEEE-754 packing for dense `[Double]` and `[Float]` vectors.
/// Preserves `-0.0`, `NaN`, and `±Infinity` without per-element plist `NSNumber` boxing.
public enum PackedVectorCodec {
    public static func packDoubles(_ values: [Double]) -> Data {
        guard !values.isEmpty else { return Data() }
        var data = Data(capacity: values.count * 8)
        for v in values {
            var le = v.bitPattern.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        return data
    }

    public static func unpackDoubles(_ data: Data) throws -> [Double] {
        guard data.count % 8 == 0 else {
            throw VarContProjectError.corruptPayload("Invalid packed Double vector length (\(data.count) bytes).")
        }
        let count = data.count / 8
        guard count > 0 else { return [] }
        return data.withUnsafeBytes { raw in
            var out = [Double]()
            out.reserveCapacity(count)
            for i in 0..<count {
                let offset = i * 8
                var bitsLE: UInt64 = 0
                withUnsafeMutableBytes(of: &bitsLE) { dst in
                    dst.copyMemory(from: UnsafeRawBufferPointer(start: raw.baseAddress!.advanced(by: offset), count: 8))
                }
                out.append(Double(bitPattern: UInt64(littleEndian: bitsLE)))
            }
            return out
        }
    }

    public static func packFloats(_ values: [Float]) -> Data {
        guard !values.isEmpty else { return Data() }
        var data = Data(capacity: values.count * 4)
        for v in values {
            var le = v.bitPattern.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        return data
    }

    public static func unpackFloats(_ data: Data) throws -> [Float] {
        guard data.count % 4 == 0 else {
            throw VarContProjectError.corruptPayload("Invalid packed Float vector length (\(data.count) bytes).")
        }
        let count = data.count / 4
        guard count > 0 else { return [] }
        return data.withUnsafeBytes { raw in
            var out = [Float]()
            out.reserveCapacity(count)
            for i in 0..<count {
                let offset = i * 4
                var bitsLE: UInt32 = 0
                withUnsafeMutableBytes(of: &bitsLE) { dst in
                    dst.copyMemory(from: UnsafeRawBufferPointer(start: raw.baseAddress!.advanced(by: offset), count: 4))
                }
                out.append(Float(bitPattern: UInt32(littleEndian: bitsLE)))
            }
            return out
        }
    }
}

/// Binary `.vc` archive container:
/// - Bytes 0..<8:   ASCII magic `"VARCONT\0"`
/// - Bytes 8..<12:  `UInt32` little-endian `formatVersion` (`1`)
/// - Bytes 12..<16: `UInt32` little-endian `flags` (`bit 0 = 1` -> zlib-compressed binary plist)
/// - Bytes 16...:   payload bytes
public enum VarContArchiveCodec {
    public static let fileExtension = "vc"
    public static let magicBytes: [UInt8] = [0x56, 0x41, 0x52, 0x43, 0x4F, 0x4E, 0x54, 0x00] // "VARCONT\0"
    public static let currentFormatVersion: UInt32 = 1
    public static let compressedFlagMask: UInt32 = 1 << 0
    private static let headerByteCount = 16

    public static func encode<T: Encodable>(_ value: T, compress: Bool = true) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let rawPlist = try encoder.encode(value)

        let payload: Data
        let flags: UInt32
        if compress && !rawPlist.isEmpty {
            payload = try (rawPlist as NSData).compressed(using: .zlib) as Data
            flags = compressedFlagMask
        } else {
            payload = rawPlist
            flags = 0
        }

        var out = Data(capacity: headerByteCount + payload.count)
        out.append(contentsOf: magicBytes)
        var verLE = currentFormatVersion.littleEndian
        withUnsafeBytes(of: &verLE) { out.append(contentsOf: $0) }
        var flagsLE = flags.littleEndian
        withUnsafeBytes(of: &flagsLE) { out.append(contentsOf: $0) }
        out.append(payload)
        return out
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        guard data.count >= headerByteCount else {
            throw VarContProjectError.invalidMagic
        }
        let headerMagic = [UInt8](data.prefix(magicBytes.count))
        guard headerMagic == magicBytes else {
            throw VarContProjectError.invalidMagic
        }

        let version = readUInt32LE(data, offset: 8)
        guard version <= currentFormatVersion && version >= 1 else {
            throw VarContProjectError.unsupportedVersion(version)
        }
        let flags = readUInt32LE(data, offset: 12)
        let compressedPayload = Data(data.dropFirst(headerByteCount))

        let plistData: Data
        if (flags & compressedFlagMask) != 0 {
            if compressedPayload.isEmpty {
                throw VarContProjectError.decompressionFailed
            }
            do {
                plistData = try (compressedPayload as NSData).decompressed(using: .zlib) as Data
            } catch {
                throw VarContProjectError.decompressionFailed
            }
        } else {
            plistData = compressedPayload
        }

        do {
            let decoder = PropertyListDecoder()
            return try decoder.decode(type, from: plistData)
        } catch {
            throw VarContProjectError.corruptPayload(error.localizedDescription)
        }
    }

    /// Validates that all stored state vectors in a decoded `BifurcationTree` and `[InnerMinimizationFrame]`
    /// match `expectedDOFs` of the reconstructed variational model.
    ///
    /// Empty `w` vectors on `tree.trivialSamples` and empty `vC`/`nullVector` eigenmodes are permitted
    /// as lightweight sentinels resolved analytically on demand via `model.homogeneousState(mu:)`.
    public static func validateDOFCounts(
        tree: BifurcationTree,
        innerFrames: [InnerMinimizationFrame],
        expectedDOFs: Int
    ) throws {
        for br in tree.branches {
            if let pt = br.points.first(where: { $0.w.count != expectedDOFs }) {
                throw VarContProjectError.modelReconstructionFailed(
                    "DOF count mismatch on branch '\(br.label)' (\(pt.w.count) vs rebuilt mesh \(expectedDOFs))."
                )
            }
            if let pt = br.folds.first(where: { $0.w.count != expectedDOFs }) {
                throw VarContProjectError.modelReconstructionFailed(
                    "DOF count mismatch on fold of branch '\(br.label)' (\(pt.w.count) vs rebuilt mesh \(expectedDOFs))."
                )
            }
            if let pt = br.maxwells.first(where: { $0.w.count != expectedDOFs }) {
                throw VarContProjectError.modelReconstructionFailed(
                    "DOF count mismatch on Maxwell point of branch '\(br.label)' (\(pt.w.count) vs rebuilt mesh \(expectedDOFs))."
                )
            }
        }
        if let pt = tree.trivialSamples.first(where: { !$0.w.isEmpty && $0.w.count != expectedDOFs }) {
            throw VarContProjectError.modelReconstructionFailed(
                "DOF count mismatch in trivial branch samples (\(pt.w.count) vs rebuilt mesh \(expectedDOFs))."
            )
        }
        if let bp = tree.trivialBifurcations.first(where: { !$0.vC.isEmpty && $0.vC.count != expectedDOFs }) {
            throw VarContProjectError.modelReconstructionFailed(
                "DOF count mismatch in trivial bifurcation mode (\(bp.vC.count) vs rebuilt mesh \(expectedDOFs))."
            )
        }
        if let sbp = tree.secondaryBifurcations.first(where: { $0.w.count != expectedDOFs || (!$0.nullVector.isEmpty && $0.nullVector.count != expectedDOFs) }) {
            throw VarContProjectError.modelReconstructionFailed(
                "DOF count mismatch in secondary bifurcation '\(sbp.parentBranchLabel)' vs rebuilt mesh \(expectedDOFs)."
            )
        }
        if let fr = innerFrames.first(where: { $0.zFree.count != expectedDOFs }) {
            throw VarContProjectError.modelReconstructionFailed(
                "DOF count mismatch in saved inner frame (\(fr.zFree.count) vs rebuilt mesh \(expectedDOFs))."
            )
        }
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        data.withUnsafeBytes { raw in
            var bitsLE: UInt32 = 0
            withUnsafeMutableBytes(of: &bitsLE) { dst in
                dst.copyMemory(from: UnsafeRawBufferPointer(start: raw.baseAddress!.advanced(by: offset), count: 4))
            }
            return UInt32(littleEndian: bitsLE)
        }
    }
}
