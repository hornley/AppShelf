import Foundation

struct ProcessCommandRunner: CommandRunning, @unchecked Sendable {
    private let maximumCapturedBytes: Int
    init(maximumCapturedBytes: Int = 2 * 1024 * 1024) {
        self.maximumCapturedBytes = max(0, maximumCapturedBytes)
    }

    func run(_ request: CommandRequest) async throws -> CommandOutput {
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        process.executableURL = request.executableURL
        process.arguments = request.arguments
        process.currentDirectoryURL = request.workingDirectory
        process.standardOutput = stdout
        process.standardError = stderr
        let state = ProcessRunState(process: process, maximumCapturedBytes: maximumCapturedBytes)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.start(stdout: stdout.fileHandleForReading, stderr: stderr.fileHandleForReading, continuation: continuation)
            }
        } onCancel: {
            state.cancel()
        }
    }
}

private final class ProcessRunState: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private let limit: Int
    private var out = Data()
    private var err = Data()
    private var stdoutTruncated = false
    private var stderrTruncated = false
    private var finishedReaders = 0
    private var status: Int32?
    private var continuation: CheckedContinuation<CommandOutput, Error>?
    private var cancelled = false

    init(process: Process, maximumCapturedBytes: Int) {
        self.process = process
        self.limit = maximumCapturedBytes
    }

    func start(stdout: FileHandle, stderr: FileHandle, continuation: CheckedContinuation<CommandOutput, Error>) {
        lock.lock(); self.continuation = continuation; lock.unlock()
        let readers = [(stdout, true), (stderr, false)]
        for (handle, isStdout) in readers {
            handle.readabilityHandler = { [weak self] handle in
                guard let self else { return }
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    self.readerFinished()
                } else {
                    self.append(chunk, stdout: isStdout)
                }
            }
        }
        process.terminationHandler = { [weak self] process in self?.processFinished(process.terminationStatus) }
        lock.lock()
        if cancelled {
            lock.unlock()
            finish(.failure(CancellationError()))
            return
        }
        do { try process.run(); lock.unlock() }
        catch { lock.unlock(); finish(.failure(error)) }
    }

    func cancel() {
        lock.lock(); cancelled = true; let running = process.isRunning; lock.unlock()
        if running { process.terminate() }
    }

    private func append(_ data: Data, stdout: Bool) {
        lock.lock(); defer { lock.unlock() }
        var buffer = stdout ? out : err
        if buffer.count + data.count > limit {
            if stdout { stdoutTruncated = true } else { stderrTruncated = true }
        }
        buffer.append(data)
        if buffer.count > limit { buffer.removeFirst(buffer.count - limit) }
        if stdout { out = buffer } else { err = buffer }
    }

    private func readerFinished() {
        lock.lock(); finishedReaders += 1
        let shouldFinish = finishedReaders == 2 && status != nil
        lock.unlock()
        if shouldFinish { finishFromState() }
    }

    private func processFinished(_ value: Int32) {
        lock.lock(); status = value
        let shouldFinish = finishedReaders == 2
        lock.unlock()
        if shouldFinish { finishFromState() }
    }

    private func finishFromState() {
        lock.lock()
        let cancelled = self.cancelled
        let stdout = stdoutTruncated ? "[stdout omitted because output exceeded the capture limit]" : String(decoding: out, as: UTF8.self)
        let stderr = stderrTruncated ? "[stderr omitted because output exceeded the capture limit]" : String(decoding: err, as: UTF8.self)
        let output = CommandOutput(stdout: stdout, stderr: stderr, terminationStatus: status ?? -1)
        lock.unlock()
        if cancelled { finish(.failure(CancellationError())) } else { finish(.success(output)) }
    }

    private func finish(_ result: Result<CommandOutput, Error>) {
        lock.lock(); let continuation = self.continuation; self.continuation = nil; lock.unlock()
        continuation?.resume(with: result)
    }
}
