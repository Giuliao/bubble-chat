import Foundation
import Darwin

/// The owner calls start/send/close on the main queue. Blocking pipe I/O never runs there.
final class JSONLChild<Event> {
    private let decode: (Data) throws -> Event?
    private let label: String
    private let process: Process
    private let input = Pipe(), output = Pipe(), errors = Pipe()
    private let writer = DispatchQueue(label: "bubble.agent.stdin")
    private var closing = false
    private var diagnostics = Data() // written by stderr worker; read only after group completion
    init(_ process: Process, label: String, decode: @escaping (Data) throws -> Event?) {
        self.process = process; self.label = label; self.decode = decode
    }

    func start(record: @escaping (Event) -> Void, failure: @escaping (String) -> Void, exit: @escaping (String) -> Void) throws {
        process.standardInput = input; process.standardOutput = output; process.standardError = errors
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        let done = DispatchGroup(), io = DispatchQueue.global(qos: .utility)
        done.enter(); io.async { [self] in
            defer { done.leave() }
            var framer = LineFramer()
            do {
                while true {
                    let bytes = output.fileHandleForReading.availableData
                    if bytes.isEmpty { break }
                    try framer.feed(bytes) { line in
                        guard let event = try decode(line) else { return }
                        DispatchQueue.main.async { record(event) }
                    }
                }
                if !framer.partial.isEmpty { throw ChatFailure("\(label) 输出了不完整的 JSONL 记录。") }
            } catch { let reason = error.localizedDescription; DispatchQueue.main.async { failure(reason) } }
        }
        done.enter(); io.async { [self] in
            defer { done.leave() }
            while true {
                let chunk = errors.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                diagnostics.append(chunk); if diagnostics.count > 4096 { diagnostics = Data(diagnostics.suffix(4096)) }
            }
        }
        done.enter(); io.async { [self] in process.waitUntilExit(); done.leave() }
        done.notify(queue: .main) { [self] in
            let note = String(decoding: diagnostics, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            exit("\(label) 已退出（\(process.terminationStatus)）" + (label != "pi" || note.isEmpty ? "。" : "：\(note.suffix(600))"))
        }
    }
    func send(_ object: Object, failure: @escaping (String) -> Void) throws {
        guard !closing else { throw ChatFailure("\(label) 连接已关闭。") }
        var data = try JSONSerialization.data(withJSONObject: object); data.append(0x0a)
        let bytes = data
        writer.async { [self] in
            do { try input.fileHandleForWriting.write(contentsOf: bytes) }
            catch { let text = error.localizedDescription; DispatchQueue.main.async { failure(text) } }
        }
    }
    func close() {
        guard !closing else { return }; closing = true
        writer.async { [self] in try? input.fileHandleForWriting.close() }
        // EOF first. Escalate only for this child if orderly shutdown stalls.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in if process.isRunning { process.terminate() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [self] in if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) } }
    }
}

typealias PiChild = JSONLChild<WireEvent>
extension JSONLChild where Event == WireEvent {
    convenience init(_ process: Process) {
        self.init(process, label: "pi") { data in
            let event = try WireEvent.decode(data)
            if case .ignored = event { return nil }
            return event
        }
    }
}
