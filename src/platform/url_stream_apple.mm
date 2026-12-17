// url_stream.h: FFmpeg's network reading through URLSession, for the Apple Watch.
//
// A data task delivers the body into a buffer, which FFmpeg's reads take from,
// waiting for it as a socket read would. The task is suspended while a good deal
// is in hand (a live stream otherwise downloads on, paused or not) and resumed as
// it is read. A seek starts a new request from that byte (Range), when the server
// takes them.

#include "url_stream.h"

#ifdef FASTPLAY_URLSESSION_IO

#import <Foundation/Foundation.h>

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <vector>

extern "C" {
#include <libavformat/avformat.h>
#include <libavutil/error.h>
#include <libavutil/mem.h>
}

namespace {

// Suspended above this much unread, resumed below the second
constexpr size_t kHighWater = 2 * 1024 * 1024;
constexpr size_t kLowWater = 512 * 1024;
constexpr int kAvioBufferSize = 64 * 1024;

struct UrlStream;

}  // namespace

// The session's delegate: hands what arrives to its stream
@interface FPUrlStreamDelegate : NSObject <NSURLSessionDataDelegate>
@property(nonatomic, assign) UrlStream* stream;
@end

namespace {

struct UrlStream {
    std::string url;
    std::string userAgent;
    AVIOInterruptCB interrupt{};
    int timeoutSeconds = 20;
    bool icy = false;

    // Shoutcast/Icecast: every `metaInterval` bytes of audio, a length byte (times
    // 16) and that much metadata, taken out here
    int64_t metaInterval = 0;
    int64_t audioUntilMeta = 0;
    int metaRemaining = -1;  // -1: in the audio; else bytes of metadata to come
    std::string metaBuilding;
    std::string icyPacket;
    std::map<std::string, std::string> headers;

    NSURLSession* session = nil;
    NSOperationQueue* queue = nil;  // the session's callbacks'
    FPUrlStreamDelegate* delegate = nil;
    NSURLSessionDataTask* task = nil;

    std::mutex mutex;
    std::condition_variable changed;
    std::deque<uint8_t> buffer;
    bool responded = false;   // the current request's response came
    bool finished = false;    // its body ended (or it failed: error set)
    bool suspended = false;
    int status = 0;
    int error = 0;            // an AVERROR once the request failed
    int64_t length = -1;      // the whole body's, from the first response
    bool ranges = false;      // the server takes Range requests
    int64_t position = 0;     // the next byte FFmpeg reads
    uint64_t generation = 0;  // which request what arrives belongs to

    bool Interrupted() const { return interrupt.callback && interrupt.callback(interrupt.opaque); }

    // Starts a request for the body from `from`, dropping anything of the last
    void Request(int64_t from) {
        uint64_t gen;
        {
            std::lock_guard<std::mutex> lock(mutex);
            buffer.clear();
            responded = finished = suspended = false;
            status = error = 0;
            position = from;
            gen = ++generation;
        }
        [task cancel];
        NSMutableURLRequest* request =
            [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithUTF8String:url.c_str()]]];
        request.timeoutInterval = timeoutSeconds;
        if (!userAgent.empty()) {
            [request setValue:[NSString stringWithUTF8String:userAgent.c_str()] forHTTPHeaderField:@"User-Agent"];
        }
        if (from > 0) [request setValue:[NSString stringWithFormat:@"bytes=%lld-", from] forHTTPHeaderField:@"Range"];
        if (icy) [request setValue:@"1" forHTTPHeaderField:@"Icy-MetaData"];
        task = [session dataTaskWithRequest:request];
        task.taskDescription = [NSString stringWithFormat:@"%llu", gen];
        [task resume];
    }

    // Waits for the current request's response: 0, or a negative AVERROR
    int WaitForResponse() {
        auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(timeoutSeconds);
        std::unique_lock<std::mutex> lock(mutex);
        while (!responded && !finished) {
            if (Interrupted()) return AVERROR_EXIT;
            if (std::chrono::steady_clock::now() > deadline) return AVERROR(ETIMEDOUT);
            changed.wait_for(lock, std::chrono::milliseconds(100));
        }
        if (error) return error;
        if (status >= 400) return AVERROR_HTTP_NOT_FOUND;
        return 0;
    }

    int Read(uint8_t* out, int size) {
        auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(timeoutSeconds);
        std::unique_lock<std::mutex> lock(mutex);
        while (buffer.empty()) {
            if (finished) return error ? error : AVERROR_EOF;
            if (Interrupted()) return AVERROR_EXIT;
            if (std::chrono::steady_clock::now() > deadline) return AVERROR(ETIMEDOUT);
            changed.wait_for(lock, std::chrono::milliseconds(100));
        }
        const int n = static_cast<int>(std::min<size_t>(buffer.size(), static_cast<size_t>(size)));
        std::copy_n(buffer.begin(), n, out);
        buffer.erase(buffer.begin(), buffer.begin() + n);
        position += n;
        if (suspended && buffer.size() < kLowWater) {
            suspended = false;
            [task resume];
        }
        return n;
    }

    int64_t Seek(int64_t offset, int whence) {
        if (whence & AVSEEK_SIZE) return length >= 0 ? length : AVERROR(ENOSYS);
        whence &= ~AVSEEK_FORCE;
        int64_t target;
        {
            std::lock_guard<std::mutex> lock(mutex);
            if (whence == SEEK_SET) target = offset;
            else if (whence == SEEK_CUR) target = position + offset;
            else if (whence == SEEK_END && length >= 0) target = length + offset;
            else return AVERROR(EINVAL);
            if (target == position) return target;
            // A little way ahead, in what has come: read past it
            if (target > position && target - position <= static_cast<int64_t>(buffer.size())) {
                buffer.erase(buffer.begin(), buffer.begin() + (target - position));
                position = target;
                return target;
            }
            if (!ranges) return AVERROR(ENOSYS);
        }
        Request(target);
        const int rc = WaitForResponse();
        if (rc < 0) return rc;
        if (status != 206 && target > 0) return AVERROR(ENOSYS);
        return target;
    }

    // Before it is deleted: nothing of the session's reaches it after this
    void Close() {
        delegate.stream = nullptr;
        [task cancel];
        task = nil;
        [session invalidateAndCancel];
        session = nil;
        [queue waitUntilAllOperationsAreFinished];  // a callback that had begun
    }

    // ---- From the session's delegate queue ----

    bool Current(NSURLSessionTask* t) const { return t.taskDescription.longLongValue == static_cast<long long>(generation); }

    void Responded(NSURLSessionTask* t, NSURLResponse* response) {
        std::lock_guard<std::mutex> lock(mutex);
        if (!Current(t)) return;
        auto* http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse*)response : nil;
        status = http ? static_cast<int>(http.statusCode) : 200;
        if (status == 200 && length < 0 && response.expectedContentLength > 0) {
            length = response.expectedContentLength;
        }
        headers.clear();
        for (NSString* key in http.allHeaderFields) {
            NSString* value = [http.allHeaderFields[key] description];
            headers[key.lowercaseString.UTF8String] = value.UTF8String ?: "";
        }
        auto metaint = headers.find("icy-metaint");
        metaInterval = icy && metaint != headers.end() ? std::atoll(metaint->second.c_str()) : 0;
        audioUntilMeta = metaInterval;
        metaRemaining = -1;
        metaBuilding.clear();
        NSString* acceptRanges = [http valueForHTTPHeaderField:@"Accept-Ranges"];
        if (status == 206 || [acceptRanges.lowercaseString containsString:@"bytes"]) ranges = true;
        responded = true;
        changed.notify_all();
    }

    void Received(NSURLSessionDataTask* t, NSData* data) {
        std::lock_guard<std::mutex> lock(mutex);
        if (!Current(t)) return;
        const auto* bytes = static_cast<const uint8_t*>(data.bytes);
        if (metaInterval <= 0) {
            buffer.insert(buffer.end(), bytes, bytes + data.length);
        } else {
            TakeApartIcy(bytes, data.length);
        }
        if (!suspended && buffer.size() > kHighWater) {
            suspended = true;
            [t suspend];
        }
        changed.notify_all();
    }

    // The audio into the buffer, the metadata out of it (the mutex held)
    void TakeApartIcy(const uint8_t* bytes, size_t size) {
        size_t i = 0;
        while (i < size) {
            if (metaRemaining == -2) {
                metaRemaining = bytes[i++] * 16;  // the length byte, come in this delivery
                metaBuilding.clear();
                if (metaRemaining == 0) {
                    metaRemaining = -1;
                    audioUntilMeta = metaInterval;
                }
            } else if (metaRemaining < 0) {
                const size_t n = std::min<size_t>(size - i, static_cast<size_t>(audioUntilMeta));
                buffer.insert(buffer.end(), bytes + i, bytes + i + n);
                i += n;
                audioUntilMeta -= static_cast<int64_t>(n);
                if (audioUntilMeta == 0 && i < size) {
                    metaRemaining = bytes[i++] * 16;  // the length byte
                    metaBuilding.clear();
                    if (metaRemaining == 0) {
                        metaRemaining = -1;
                        audioUntilMeta = metaInterval;
                    }
                } else if (audioUntilMeta == 0) {
                    metaRemaining = -2;  // the length byte is in the next delivery
                }
            } else {
                const size_t n = std::min<size_t>(size - i, static_cast<size_t>(metaRemaining));
                metaBuilding.append(reinterpret_cast<const char*>(bytes + i), n);
                i += n;
                metaRemaining -= static_cast<int>(n);
                if (metaRemaining == 0) {
                    // Padded with zeros to a multiple of 16
                    icyPacket = metaBuilding.substr(0, metaBuilding.find('\0'));
                    metaRemaining = -1;
                    audioUntilMeta = metaInterval;
                }
            }
        }
    }

    void Completed(NSURLSessionTask* t, NSError* failure) {
        std::lock_guard<std::mutex> lock(mutex);
        if (!Current(t)) return;
        if (failure && failure.code != NSURLErrorCancelled) {
            error = failure.code == NSURLErrorTimedOut ? AVERROR(ETIMEDOUT) : AVERROR(EIO);
            NSLog(@"FastPlay: %s: %@", url.c_str(), failure.localizedDescription);
        }
        finished = true;
        changed.notify_all();
    }
};

std::mutex g_oursMutex;
std::set<const AVIOContext*> g_ours;

int ReadPacket(void* opaque, uint8_t* buf, int size) {
    return static_cast<UrlStream*>(opaque)->Read(buf, size);
}

int64_t SeekPacket(void* opaque, int64_t offset, int whence) {
    return static_cast<UrlStream*>(opaque)->Seek(offset, whence);
}

bool IsHttp(const char* url) {
    return strncasecmp(url, "http://", 7) == 0 || strncasecmp(url, "https://", 8) == 0;
}

}  // namespace

@implementation FPUrlStreamDelegate
- (void)URLSession:(NSURLSession*)session
              dataTask:(NSURLSessionDataTask*)dataTask
    didReceiveResponse:(NSURLResponse*)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    if (UrlStream* s = self.stream) s->Responded(dataTask, response);
    completionHandler(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession*)session dataTask:(NSURLSessionDataTask*)dataTask didReceiveData:(NSData*)data {
    if (UrlStream* s = self.stream) s->Received(dataTask, data);
}
- (void)URLSession:(NSURLSession*)session task:(NSURLSessionTask*)task didCompleteWithError:(NSError*)error {
    if (UrlStream* s = self.stream) s->Completed(task, error);
}
@end

int UrlStreamOpen(AVIOContext** pb, const char* url, const AVIOInterruptCB* interrupt, const std::string& userAgent,
                  int timeoutSeconds, bool icy) {
    *pb = nullptr;
    auto* stream = new UrlStream();
    stream->icy = icy;
    stream->url = url;
    stream->userAgent = userAgent;
    stream->timeoutSeconds = timeoutSeconds;
    if (interrupt) stream->interrupt = *interrupt;
    @autoreleasepool {
        stream->delegate = [FPUrlStreamDelegate new];
        stream->delegate.stream = stream;
        NSURLSessionConfiguration* config = NSURLSessionConfiguration.defaultSessionConfiguration;
        config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        config.URLCache = nil;
        stream->queue = [NSOperationQueue new];
        stream->queue.maxConcurrentOperationCount = 1;
        stream->session = [NSURLSession sessionWithConfiguration:config delegate:stream->delegate
                                                   delegateQueue:stream->queue];
    }
    stream->Request(0);
    const int rc = stream->WaitForResponse();
    if (rc < 0) {
        stream->Close();
        delete stream;
        return rc;
    }
    auto* buffer = static_cast<uint8_t*>(av_malloc(kAvioBufferSize));
    AVIOContext* io = avio_alloc_context(buffer, kAvioBufferSize, 0, stream, ReadPacket, nullptr, SeekPacket);
    if (!io) {
        av_free(buffer);
        stream->Close();
        delete stream;
        return AVERROR(ENOMEM);
    }
    io->seekable = stream->length > 0 && stream->ranges ? AVIO_SEEKABLE_NORMAL : 0;
    {
        std::lock_guard<std::mutex> lock(g_oursMutex);
        g_ours.insert(io);
    }
    *pb = io;
    return 0;
}

std::string UrlStreamIcyPacket(const AVIOContext* pb) {
    if (!UrlStreamIsOurs(pb)) return "";
    auto* stream = static_cast<UrlStream*>(pb->opaque);
    std::lock_guard<std::mutex> lock(stream->mutex);
    return stream->icyPacket;
}

std::string UrlStreamHeader(const AVIOContext* pb, const char* name) {
    if (!UrlStreamIsOurs(pb)) return "";
    auto* stream = static_cast<UrlStream*>(pb->opaque);
    std::lock_guard<std::mutex> lock(stream->mutex);
    auto it = stream->headers.find(name);
    return it == stream->headers.end() ? "" : it->second;
}

bool UrlStreamIsOurs(const AVIOContext* pb) {
    std::lock_guard<std::mutex> lock(g_oursMutex);
    return pb && g_ours.count(pb) > 0;
}

void UrlStreamClose(AVIOContext** pb) {
    if (!pb || !*pb) return;
    if (!UrlStreamIsOurs(*pb)) {
        avio_closep(pb);
        return;
    }
    {
        std::lock_guard<std::mutex> lock(g_oursMutex);
        g_ours.erase(*pb);
    }
    auto* stream = static_cast<UrlStream*>((*pb)->opaque);
    stream->Close();
    delete stream;
    av_freep(&(*pb)->buffer);
    avio_context_free(pb);
}

int UrlStreamIoOpen(AVFormatContext* s, AVIOContext** pb, const char* url, int flags, AVDictionary** options) {
    if (IsHttp(url) && !(flags & AVIO_FLAG_WRITE)) {
        const AVDictionaryEntry* agent = options && *options ? av_dict_get(*options, "user_agent", nullptr, 0) : nullptr;
        return UrlStreamOpen(pb, url, &s->interrupt_callback, agent ? agent->value : "", 20);
    }
    return avio_open2(pb, url, flags, &s->interrupt_callback, options);
}

int UrlStreamIoClose(AVFormatContext*, AVIOContext* pb) {
    UrlStreamClose(&pb);
    return 0;
}

#endif  // FASTPLAY_URLSESSION_IO
