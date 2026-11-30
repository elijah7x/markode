import Darwin
import Foundation

final class TivanoSocket {
    private var fd: Int32
    private var buffer = Data()

    private init(fd: Int32) {
        self.fd = fd
    }

    deinit {
        close()
    }

    static func connect(path: String, timeout: TimeInterval) throws -> TivanoSocket {
        let expectedUID = Darwin.getuid()
        let parentPath = (path as NSString).deletingLastPathComponent
        let grandparentPath = (parentPath as NSString).deletingLastPathComponent

        guard !parentPath.isEmpty, !grandparentPath.isEmpty, parentPath != path,
              grandparentPath != parentPath
        else {
            throw TivanoClientError.transport("endpoint_permission")
        }

        try validateNode(path: grandparentPath, expectedType: S_IFDIR, expectedUID: expectedUID)
        try validateNode(path: parentPath, expectedType: S_IFDIR, expectedUID: expectedUID)
        try validateNode(path: path, expectedType: S_IFSOCK, expectedUID: expectedUID)

        let rawFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard rawFD >= 0 else {
            let err = Darwin.errno
            throw TivanoClientError.transport("connect_errno_\(err)")
        }

        var keepOpen = false
        defer {
            if !keepOpen {
                _ = Darwin.close(rawFD)
            }
        }

        let currentFlags = Darwin.fcntl(rawFD, F_GETFD)
        if currentFlags >= 0 {
            _ = Darwin.fcntl(rawFD, F_SETFD, currentFlags | FD_CLOEXEC)
        }

        var noSigPipe: Int32 = 1
        _ = withUnsafeBytes(of: &noSigPipe) { ptr in
            Darwin.setsockopt(rawFD, SOL_SOCKET, SO_NOSIGPIPE, ptr.baseAddress, socklen_t(ptr.count))
        }

        let clampedTimeout = max(0.001, timeout)
        let wholeSeconds = Int(clampedTimeout.rounded(.down))
        let micros = Int32(((clampedTimeout - Double(wholeSeconds)) * 1_000_000).rounded(.down))
        var tv = timeval(tv_sec: wholeSeconds, tv_usec: max(0, min(999_999, micros)))
        _ = withUnsafeBytes(of: &tv) { ptr in
            Darwin.setsockopt(rawFD, SOL_SOCKET, SO_RCVTIMEO, ptr.baseAddress, socklen_t(ptr.count))
        }
        _ = withUnsafeBytes(of: &tv) { ptr in
            Darwin.setsockopt(rawFD, SOL_SOCKET, SO_SNDTIMEO, ptr.baseAddress, socklen_t(ptr.count))
        }

        var addr = sockaddr_un()
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)
        let sunPathCapacity = MemoryLayout.size(ofValue: addr.sun_path)
        let pathBytes = Array(path.utf8)
        guard !pathBytes.contains(0), pathBytes.count + 1 <= sunPathCapacity else {
            throw TivanoClientError.transport("path_too_long")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
            for (idx, byte) in pathBytes.enumerated() {
                rawBuf[idx] = byte
            }
            rawBuf[pathBytes.count] = 0
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connectRC: Int32 = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                while true {
                    let rc = Darwin.connect(rawFD, saPtr, addrLen)
                    if rc == 0 { return 0 }
                    if Darwin.errno == EINTR { continue }
                    return -1
                }
            }
        }
        if connectRC != 0 {
            let err = Darwin.errno
            if err == ENOENT || err == ECONNREFUSED {
                throw TivanoClientError.notRunning
            }
            throw TivanoClientError.transport("connect_errno_\(err)")
        }

        var peerUID: uid_t = 0
        var peerGID: gid_t = 0
        if Darwin.getpeereid(rawFD, &peerUID, &peerGID) != 0 || peerUID != expectedUID {
            throw TivanoClientError.transport("peer_mismatch")
        }

        keepOpen = true
        return TivanoSocket(fd: rawFD)
    }

    func send(_ data: Data) throws {
        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var offset = 0
            while offset < rawBuf.count {
                let written = Darwin.send(fd, base.advanced(by: offset), rawBuf.count - offset, 0)
                if written > 0 {
                    offset += written
                } else if written == 0 {
                    throw TivanoClientError.transport("closed")
                } else {
                    let err = Darwin.errno
                    if err == EINTR { continue }
                    if err == EAGAIN || err == EWOULDBLOCK {
                        throw TivanoClientError.transport("timeout")
                    }
                    throw TivanoClientError.transport("send_errno_\(err)")
                }
            }
        }
    }

    func receiveFrame(limit: Int = TivanoWire.maxFrame) throws -> Data {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            do {
                if let payload = try TivanoWire.takeFrame(&buffer, limit: limit) {
                    return payload
                }
            } catch TivanoWireError.frameTooLarge {
                throw TivanoClientError.transport("frame_too_large")
            } catch {
                throw TivanoClientError.transport("malformed")
            }

            let bytesRead = chunk.withUnsafeMutableBytes { rawBuf -> Int in
                Darwin.recv(fd, rawBuf.baseAddress, rawBuf.count, 0)
            }
            if bytesRead > 0 {
                buffer.append(contentsOf: chunk[0..<bytesRead])
            } else if bytesRead == 0 {
                throw TivanoClientError.transport("closed")
            } else {
                let err = Darwin.errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK {
                    throw TivanoClientError.transport("timeout")
                }
                throw TivanoClientError.transport("recv_errno_\(err)")
            }
        }
    }

    func close() {
        if fd >= 0 {
            _ = Darwin.close(fd)
            fd = -1
        }
    }

    private static func validateNode(
        path: String,
        expectedType: mode_t,
        expectedUID: uid_t
    ) throws {
        var st = Darwin.stat()
        if Darwin.lstat(path, &st) != 0 {
            if Darwin.errno == ENOENT {
                throw TivanoClientError.notRunning
            }
            throw TivanoClientError.transport("endpoint_permission")
        }
        guard (st.st_mode & S_IFMT) == expectedType,
              st.st_uid == expectedUID,
              (st.st_mode & mode_t(0o077)) == 0
        else {
            throw TivanoClientError.transport("endpoint_permission")
        }
    }
}
