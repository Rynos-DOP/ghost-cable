import Foundation
import FluidAudio

// Each request is one bounded window of mono Float32 samples at 16 kHz.
// The model stays loaded. Decoder state never carries across recordings.
@main struct Captions {
    static func read(_ count: Int) throws -> Data? {
        var data = Data()
        while data.count < count {
            guard let chunk = try FileHandle.standardInput.read(upToCount: count-data.count), !chunk.isEmpty else { return nil }
            data.append(chunk)
        }
        return data
    }
    static func main() async throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3")
        let models = try AsrModels.loadLocal(from: directory,version: .v3)
        let version = AsrModelVersion.v3
        let manager = AsrManager(config: ASRConfig(tdtConfig:TdtConfig(blankId:version.blankId),encoderHiddenSize:version.encoderHiddenSize))
        try await manager.loadModels(models)
        while let header = try read(4) {
            let size = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
            guard size > 0, size <= 8*16000*4, size%4 == 0, let data = try read(size) else { return }
            let samples = data.withUnsafeBytes { Array($0.bindMemory(to:Float.self)) }
            try await manager.loadModels(models)
            var decoder = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
            let result = try await manager.transcribe(samples,decoderState:&decoder)
            var reply = try JSONEncoder().encode(["caption":result.text])
            reply.append(10)
            try FileHandle.standardOutput.write(contentsOf:reply)
        }
    }
}
