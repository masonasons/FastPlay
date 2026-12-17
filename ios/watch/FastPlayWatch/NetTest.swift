#if DEBUG
import AVFoundation
import Foundation

/// "-FPNetTest": what of the network the watch lets FastPlay use, with its audio
/// session active: a DNS lookup, a plain socket connection (as FFmpeg makes), and a
/// URLSession request, each logged with how long it took.
enum NetTest {
    static let host = "stream.live.vc.bbcmedia.co.uk"

    static func run() {
        AVAudioSession.sharedInstance().activate(options: []) { activated, error in
            NSLog("FPNetTest: session active %d %@", activated, error.map { String(describing: $0) } ?? "")
            DispatchQueue.global().async {
                sockets()
                urlSession()
            }
        }
    }

    private static func sockets() {
        var start = Date()
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        let lookup = getaddrinfo(host, "443", &hints, &result)
        NSLog("FPNetTest: getaddrinfo %d in %.2fs", lookup, Date().timeIntervalSince(start))
        guard lookup == 0, let info = result else { return }
        defer { freeaddrinfo(result) }

        start = Date()
        let fd = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
        guard fd >= 0 else { return NSLog("FPNetTest: socket() failed, errno %d", errno) }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        let rc = connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen)
        let connectErrno = errno
        if rc == 0 {
            return NSLog("FPNetTest: connect at once in %.2fs", Date().timeIntervalSince(start))
        }
        guard connectErrno == EINPROGRESS else {
            return NSLog("FPNetTest: connect failed at once, errno %d (%s)", connectErrno, strerror(connectErrno))
        }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let ready = poll(&pfd, 1, 8000)
        var soError: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len)
        NSLog("FPNetTest: connect poll %d, revents %d, SO_ERROR %d (%s) in %.2fs", ready, pfd.revents, soError,
              strerror(soError), Date().timeIntervalSince(start))
    }

    private static func urlSession() {
        let start = Date()
        var request = URLRequest(url: URL(string: "https://\(host)/bbc_world_service")!)
        request.timeoutInterval = 10
        let task = URLSession.shared.dataTask(with: request) { _, response, error in
            NSLog("FPNetTest: URLSession status %d, error %@ in %.2fs", (response as? HTTPURLResponse)?.statusCode ?? -1,
                  error.map { String(describing: $0) } ?? "none", Date().timeIntervalSince(start))
        }
        // A live stream never ends: the first response is enough
        task.resume()
        DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
            NSLog("FPNetTest: URLSession after 6s: state %d, bytes %lld", task.state.rawValue, task.countOfBytesReceived)
            task.cancel()
        }
    }
}
#endif
