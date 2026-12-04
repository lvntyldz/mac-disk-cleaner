import Foundation

enum NcduScannerError: LocalizedError {
    case binaryNotFound
    case targetDoesNotExist(String)
    case processFailed(Int32, String)
    case invalidJsonOutput
    case cancelled

    var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "ncdu was not found. Please make sure it is installed with 'brew install ncdu'."
        case .targetDoesNotExist(let path):
            return "Folder to scan was not found: \(path)"
        case .processFailed(let code, let stderr):
            return "ncdu scan ended with error code (\(code)): \(stderr)"
        case .invalidJsonOutput:
            return "Could not read the ncdu JSON output."
        case .cancelled:
            return "Scan was cancelled."
        }
    }
}

struct ScanProgress: Sendable {
    let bytesRead: Int64
    let latestItemName: String
}

final class NcduScanner: @unchecked Sendable {
    private let lock = NSLock()
    private var activeProcess: Process?
    private var isCancelled = false

    static func resolveBinaryPath() -> String? {
        var candidates: [String] = []
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("bin/ncdu").path {
            candidates.append(bundled)
        }
        candidates.append(NcduInstallerService.managedBinaryURL.path)
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/ncdu",
            "/usr/local/bin/ncdu",
            "/opt/local/bin/ncdu",
            "/usr/bin/ncdu"
        ])

        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    func cancelActiveScan() {
        lock.lock()
        isCancelled = true
        let process = activeProcess
        lock.unlock()

        if let process, process.isRunning {
            process.terminate()
        }
    }

    func scanDirectory(
        at rawPath: String,
        onProgress: (@Sendable (ScanProgress) -> Void)? = nil
    ) async throws -> DiskNode {
        let path = (rawPath as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else {
            throw NcduScannerError.targetDoesNotExist(path)
        }

        resetCancellationFlag()

        if let binaryPath = Self.resolveBinaryPath() {
            return try await withTaskCancellationHandler {
                try await runNcduProcess(binaryPath: binaryPath, targetPath: path, onProgress: onProgress)
            } onCancel: {
                self.cancelActiveScan()
            }
        }

        return try await withTaskCancellationHandler {
            try await runNativeFallbackScan(targetPath: path, onProgress: onProgress)
        } onCancel: {
            self.cancelActiveScan()
        }
    }

    private func resetCancellationFlag() {
        lock.withLock {
            isCancelled = false
        }
    }

    private func runNcduProcess(
        binaryPath: String,
        targetPath: String,
        onProgress: (@Sendable (ScanProgress) -> Void)?
    ) async throws -> DiskNode {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: binaryPath)
                process.arguments = ["-0", "-x", "-o", "-", targetPath]

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                self.lock.lock()
                if self.isCancelled {
                    self.lock.unlock()
                    continuation.resume(throwing: NcduScannerError.cancelled)
                    return
                }
                self.activeProcess = process
                self.lock.unlock()

                var stdoutData = Data()
                var stderrData = Data()
                let group = DispatchGroup()

                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let handle = stdoutPipe.fileHandleForReading
                    var lastReportedBytes: Int64 = 0
                    while true {
                        let chunk = handle.availableData
                        if chunk.isEmpty { break }
                        stdoutData.append(chunk)
                        let totalBytes = Int64(stdoutData.count)
                        if let onProgress, totalBytes - lastReportedBytes >= 65_536 {
                            lastReportedBytes = totalBytes
                            let snippet = Self.extractLastName(from: chunk) ?? (targetPath as NSString).lastPathComponent
                            onProgress(ScanProgress(bytesRead: totalBytes, latestItemName: snippet))
                        }
                    }
                    group.leave()
                }

                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                do {
                    try process.run()
                } catch {
                    self.clearActiveProcess()
                    continuation.resume(throwing: error)
                    return
                }

                process.waitUntilExit()
                group.wait()

                self.lock.lock()
                let wasCancelled = self.isCancelled
                self.activeProcess = nil
                self.lock.unlock()

                if wasCancelled {
                    continuation.resume(throwing: NcduScannerError.cancelled)
                    return
                }

                if process.terminationStatus != 0 && stdoutData.isEmpty {
                    let errText = String(data: stderrData, encoding: .utf8) ?? ""
                    continuation.resume(throwing: NcduScannerError.processFailed(process.terminationStatus, errText))
                    return
                }

                do {
                    let rootNode = try Self.parseNcduJson(stdoutData, fallbackRootPath: targetPath)
                    continuation.resume(returning: rootNode)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func clearActiveProcess() {
        lock.lock()
        activeProcess = nil
        lock.unlock()
    }

    private static func extractLastName(from chunk: Data) -> String? {
        guard let text = String(data: chunk, encoding: .utf8) else { return nil }
        guard let range = text.range(of: "\"name\":\"", options: .backwards) else { return nil }
        let after = text[range.upperBound...]
        guard let endQuote = after.firstIndex(of: "\"") else { return nil }
        let value = String(after[..<endQuote])
        return value.isEmpty ? nil : value
    }

    static func parseNcduJson(_ data: Data, fallbackRootPath: String) throws -> DiskNode {
        let jsonObject = try JSONSerialization.jsonObject(with: data, options: [])
        guard let rootEnvelope = jsonObject as? [Any],
              rootEnvelope.count >= 4,
              let rootDirArray = rootEnvelope[3] as? [Any] else {
            throw NcduScannerError.invalidJsonOutput
        }

        guard let parsed = parseDirectoryArray(rootDirArray, parentPath: nil, fallbackPath: fallbackRootPath) else {
            throw NcduScannerError.invalidJsonOutput
        }
        return parsed
    }

    private static func parseDirectoryArray(
        _ array: [Any],
        parentPath: String?,
        fallbackPath: String
    ) -> DiskNode? {
        guard let header = array.first as? [String: Any] else { return nil }
        if header["excluded"] != nil { return nil }

        let rawName = (header["name"] as? String) ?? (fallbackPath as NSString).lastPathComponent
        let fullPath: String
        let displayName: String

        if let parentPath {
            fullPath = parentPath == "/" ? "/\(rawName)" : "\(parentPath)/\(rawName)"
            displayName = rawName
        } else {
            fullPath = rawName.hasPrefix("/") ? rawName : fallbackPath
            displayName = (fullPath as NSString).lastPathComponent.isEmpty ? "/" : (fullPath as NSString).lastPathComponent
        }

        var totalDiskSize = int64Value(header["dsize"])
        var totalApparentSize = int64Value(header["asize"])
        var totalItems = 1
        let readError = (header["read_error"] as? Bool) ?? false

        var children: [DiskNode] = []
        children.reserveCapacity(max(0, array.count - 1))

        if array.count > 1 {
            for index in 1..<array.count {
                let element = array[index]
                if let subArray = element as? [Any] {
                    if let childDir = parseDirectoryArray(subArray, parentPath: fullPath, fallbackPath: fullPath) {
                        totalDiskSize += childDir.diskSize
                        totalApparentSize += childDir.apparentSize
                        totalItems += childDir.itemCount
                        children.append(childDir)
                    }
                } else if let fileDict = element as? [String: Any] {
                    if fileDict["excluded"] != nil { continue }
                    guard let fileName = fileDict["name"] as? String else { continue }
                    let filePath = fullPath == "/" ? "/\(fileName)" : "\(fullPath)/\(fileName)"
                    let fileDSize = int64Value(fileDict["dsize"])
                    let fileASize = int64Value(fileDict["asize"])
                    let fileReadErr = (fileDict["read_error"] as? Bool) ?? false

                    let fileNode = DiskNode(
                        id: filePath,
                        name: fileName,
                        path: filePath,
                        isDirectory: false,
                        diskSize: fileDSize,
                        apparentSize: fileASize,
                        itemCount: 1,
                        hasReadError: fileReadErr,
                        children: []
                    )
                    totalDiskSize += fileDSize
                    totalApparentSize += fileASize
                    totalItems += 1
                    children.append(fileNode)
                }
            }
        }

        children.sort { $0.effectiveSize > $1.effectiveSize }

        return DiskNode(
            id: fullPath,
            name: displayName,
            path: fullPath,
            isDirectory: true,
            diskSize: totalDiskSize,
            apparentSize: totalApparentSize,
            itemCount: totalItems,
            hasReadError: readError,
            children: children
        )
    }

    private static func int64Value(_ raw: Any?) -> Int64 {
        if let int64 = raw as? Int64 { return int64 }
        if let int = raw as? Int { return Int64(int) }
        if let num = raw as? NSNumber { return num.int64Value }
        return 0
    }

    private func isScanCancelled() -> Bool {
        lock.withLock { isCancelled }
    }

    private func runNativeFallbackScan(
        targetPath: String,
        onProgress: (@Sendable (ScanProgress) -> Void)?
    ) async throws -> DiskNode {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let rootURL = URL(fileURLWithPath: targetPath)
                let rootVolume = (try? rootURL.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
                var scannedCount: Int64 = 0

                do {
                    let node = try self.scanFallbackDirectory(
                        url: rootURL,
                        rootVolume: rootVolume,
                        scannedCount: &scannedCount,
                        onProgress: onProgress
                    )
                    continuation.resume(returning: node)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func scanFallbackDirectory(
        url: URL,
        rootVolume: NSObject?,
        scannedCount: inout Int64,
        onProgress: (@Sendable (ScanProgress) -> Void)?
    ) throws -> DiskNode {
        if isScanCancelled() {
            throw NcduScannerError.cancelled
        }

        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .volumeIdentifierKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .totalFileSizeKey,
            .fileSizeKey
        ]

        let fm = FileManager.default
        var readError = false
        let entries: [URL]
        do {
            entries = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys), options: [])
        } catch {
            entries = []
            readError = true
        }

        var totalDisk: Int64 = 0
        var totalApparent: Int64 = 0
        var totalItems = 1
        var children: [DiskNode] = []
        children.reserveCapacity(entries.count)

        for entryURL in entries {
            if isScanCancelled() {
                throw NcduScannerError.cancelled
            }

            guard let values = try? entryURL.resourceValues(forKeys: keys) else { continue }
            if values.isSymbolicLink == true { continue }

            if let rootVolume,
               let entryVol = values.volumeIdentifier as? NSObject,
               !rootVolume.isEqual(entryVol) {
                continue
            }

            scannedCount += 1
            if let onProgress, scannedCount % 500 == 0 {
                onProgress(ScanProgress(bytesRead: scannedCount * 128, latestItemName: entryURL.lastPathComponent))
            }

            if values.isDirectory == true {
                let subDir = try scanFallbackDirectory(
                    url: entryURL,
                    rootVolume: rootVolume,
                    scannedCount: &scannedCount,
                    onProgress: onProgress
                )
                totalDisk += subDir.diskSize
                totalApparent += subDir.apparentSize
                totalItems += subDir.itemCount
                children.append(subDir)
            } else {
                let dSize = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
                let aSize = Int64(values.totalFileSize ?? values.fileSize ?? 0)
                let child = DiskNode(
                    id: entryURL.path,
                    name: entryURL.lastPathComponent,
                    path: entryURL.path,
                    isDirectory: false,
                    diskSize: dSize,
                    apparentSize: aSize,
                    itemCount: 1,
                    hasReadError: false,
                    children: []
                )
                totalDisk += dSize
                totalApparent += aSize
                totalItems += 1
                children.append(child)
            }
        }

        children.sort { $0.effectiveSize > $1.effectiveSize }
        let name = url.path == "/" ? "/" : url.lastPathComponent

        return DiskNode(
            id: url.path,
            name: name,
            path: url.path,
            isDirectory: true,
            diskSize: totalDisk,
            apparentSize: totalApparent,
            itemCount: totalItems,
            hasReadError: readError,
            children: children
        )
    }
}
