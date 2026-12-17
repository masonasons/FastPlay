// Network streams for FFmpeg through the system's own HTTP (URLSession), where
// FFmpeg's sockets are not allowed: on the Apple Watch, an app may not open its own
// connections (connect() fails with "no route to host"), only URLSession's.
// FASTPLAY_URLSESSION_IO is defined where this is used (url_stream_apple.mm).
#pragma once

#ifdef FASTPLAY_URLSESSION_IO

#include <string>

extern "C" {
#include <libavformat/avio.h>
}

// Opens an http(s) address for reading, as avio_open2 would: 0 and *pb, or a
// negative AVERROR. Seekable when the server says how long it is and takes ranges.
// `interrupt` is checked while waiting, as FFmpeg's own reading does.
int UrlStreamOpen(AVIOContext** pb, const char* url, const AVIOInterruptCB* interrupt, const std::string& userAgent,
                  int timeoutSeconds, bool icy = false);

// With `icy`, a Shoutcast/Icecast stream's titles are asked for and taken out of
// the audio, as FFmpeg's own HTTP does: the last metadata ("StreamTitle='...';"),
// empty until one comes, and the response's headers by lower-case name ("icy-name").
std::string UrlStreamIcyPacket(const AVIOContext* pb);
std::string UrlStreamHeader(const AVIOContext* pb, const char* name);

// Whether a reader is one of these (they must be closed with UrlStreamClose, not
// avio_close, which takes any reader for one of FFmpeg's own)
bool UrlStreamIsOurs(const AVIOContext* pb);

// Closes one of these, or any other reader with avio_closep
void UrlStreamClose(AVIOContext** pb);

// For an AVFormatContext's io_open and io_close2, so that what a demuxer opens by
// itself (an HLS playlist's segments) comes through URLSession too
int UrlStreamIoOpen(struct AVFormatContext* s, AVIOContext** pb, const char* url, int flags, AVDictionary** options);
int UrlStreamIoClose(struct AVFormatContext* s, AVIOContext* pb);

#endif
