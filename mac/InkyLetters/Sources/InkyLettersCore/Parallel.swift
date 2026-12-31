import Foundation

/// An order-preserving map across all cores, for independent per-file work.
enum Parallel {
    static func map<Input: Sendable, Output: Sendable>(
        _ inputs: [Input],
        _ transform: @Sendable (Input) -> Output
    ) -> [Output] {
        // Several chunks per core, so one run of long notes does not leave the others idle.
        let chunks = min(inputs.count, ProcessInfo.processInfo.activeProcessorCount * 8)
        guard chunks > 1 else { return inputs.map(transform) }
        return [Output](unsafeUninitializedCapacity: inputs.count) { buffer, count in
            // Each index is written by exactly one chunk.
            nonisolated(unsafe) let out = buffer
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                for i in (chunk * inputs.count / chunks)..<((chunk + 1) * inputs.count / chunks) {
                    out.initializeElement(at: i, to: transform(inputs[i]))
                }
            }
            count = inputs.count
        }
    }
}
