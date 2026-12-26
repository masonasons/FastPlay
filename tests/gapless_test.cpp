// Gapless playback through the whole engine, on miniaudio's null device: tones that
// carry on from one file into the next are played, and what the device is handed is
// checked at the join. Takes about 15 seconds (the null device plays in real time).
// Given two files, it plays those instead.
//
// Build the engine library (as engine.yml does), then compile this with its flags
// and link it with its objects and libraries: flags.make and link.txt, in the build
// folder's CMakeFiles/fastplay_engine.dir. Not on Windows (setenv).
#include "audio.h"
#include "audio_internal.h"
#include "globals.h"

#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <future>
#include <mutex>
#include <thread>
#include <vector>

// (support.cpp's event thread)
namespace fpe { void StartEventThread(); void StopEventThread(); void Flush(); }

namespace {

const double kPi = 3.14159265358979323846;
const double kHz = 441.0;

// `frames` of a sine from sample `from` of it, so two can carry on one from the other
class Tone : public audio::Decoder {
public:
    Tone(int rate, int64_t from, int64_t frames, float level = 0.5f)
        : m_rate(rate), m_from(from), m_frames(frames), m_level(level) {}
    int SampleRate() const override { return m_rate; }
    int Read(float* out, int frames) override {
        int n = static_cast<int>(std::min<int64_t>(frames, m_frames - m_at));
        for (int i = 0; i < n; i++, m_at++) {
            out[i * 2] = out[i * 2 + 1] =
                m_level * static_cast<float>(std::sin(2 * kPi * kHz * static_cast<double>(m_from + m_at) / m_rate));
        }
        return n;
    }
    bool Seek(double seconds) override {
        m_at = std::min<int64_t>(m_frames, std::llround(seconds * m_rate));
        return true;
    }
    void Abort() override {}
    double Length() const override { return static_cast<double>(m_frames) / m_rate; }
    bool IsLive() const override { return false; }
    std::string Tag(const std::string&) const override { return ""; }
    std::string StreamTitle() const override { return ""; }
    std::vector<Chapter> Chapters() const override { return {}; }
    int Bitrate() const override { return 0; }
    bool IsVbr() const override { return false; }
    int SourceChannels() const override { return 2; }
    int SourceSampleRate() const override { return m_rate; }
    int SourceBits() const override { return 16; }
    std::string CodecName() const override { return "tone"; }

private:
    int m_rate;
    int64_t m_from, m_frames, m_at = 0;
    float m_level;
};

struct Session {
    audio::Player player;
    std::mutex mutex;
    std::vector<float> heard;  // left
    int nexts = 0, advanced = 0, ends = 0;
    std::mutex queueMutex;
    std::vector<std::function<void()>> queue;

    Session() {
        player.Init(L"", 200);
        player.SetOutputMonitor(
            [](const float* s, int frames, int, int, void* user) {
                auto* self = static_cast<Session*>(user);
                std::lock_guard<std::mutex> lock(self->mutex);
                for (int i = 0; i < frames; i++) self->heard.push_back(s[i * 2]);
            },
            this);
        OnNext([this]() {
            nexts++;
            if (player.AdvanceToNext()) advanced++;
        });
        player.SetEndHandler([this]() { Post([this]() { ends++; }); });
    }
    // The player is used from one thread, as from an app's UI thread: what it calls
    // back on the event thread is queued, and run by Pump()
    void Post(std::function<void()> fn) {
        std::lock_guard<std::mutex> lock(queueMutex);
        queue.push_back(std::move(fn));
    }
    void OnNext(std::function<void()> fn) {
        player.SetNextHandler([this, fn]() { Post(fn); });
    }
    void Pump(int ms) {
        const auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(ms);
        do {
            std::vector<std::function<void()>> now;
            {
                std::lock_guard<std::mutex> lock(queueMutex);
                now.swap(queue);
            }
            for (auto& fn : now) fn();
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        } while (std::chrono::steady_clock::now() < until);
    }
    ~Session() {
        player.Shutdown();
        fpe::Flush();  // nothing on its way to Post() any more
    }
    // Played to the end, and said so once
    bool WaitEnd(double seconds) {
        for (int i = 0; i < seconds * 100 && ends == 0; i++) Pump(10);
        Pump(50);
        return ends == 1;
    }
    // Without the silence before and after
    std::vector<float> Sound() {
        std::lock_guard<std::mutex> lock(mutex);
        size_t a = 0, b = heard.size();
        while (a < b && std::fabs(heard[a]) < 1e-4f) a++;
        while (b > a && std::fabs(heard[b - 1]) < 1e-4f) b--;
        return std::vector<float>(heard.begin() + a, heard.begin() + b);
    }
};

// The furthest the sound strays from an unbroken sine: x[n+1] + x[n-1] = 2cos(w)x[n].
// Clear of the ends (the fade in, the last ring of the resampler).
double Break(const std::vector<float>& x, double rate, size_t margin = 1000) {
    const double c = 2 * std::cos(2 * kPi * kHz / rate);
    double worst = 0;
    for (size_t i = margin; i + margin < x.size(); i++) {
        worst = std::max(worst, std::fabs(x[i + 1] + x[i - 1] - c * x[i]));
    }
    return worst;
}
// The longest quiet stretch after the fade in at the start, in frames (a sine's own
// zero crossings are a few)
int Quiet(const std::vector<float>& x, size_t* where = nullptr) {
    int worst = 0, run = 0;
    for (size_t i = 500; i < x.size(); i++) {
        run = std::fabs(x[i]) < 0.005f ? run + 1 : 0;
        if (run > worst && where) *where = i;
        worst = std::max(worst, run);
    }
    return worst;
}

bool Check(std::string& log, bool ok, const char* what, double value) {
    char line[200];
    snprintf(line, sizeof line, "  %s %s (%.6g)\n", ok ? "ok  " : "FAIL", what, value);
    log += line;
    return ok;
}
std::unique_ptr<Tone> Make(int rate, int64_t from, int64_t frames, float level = 0.5f) {
    return std::make_unique<Tone>(rate, from, frames, level);
}
const auto kSig = TempoAlgorithm::Signalsmith;

using Test = std::function<bool(std::string&)>;

// Two or more pieces of one tone, joined
bool Pieces(std::string& log, int rate, int rate2, float tempo, float pitch, TempoAlgorithm algorithm, double allow) {
    Session s;
    const int out = s.player.MixSampleRate();
    const int64_t a = rate * 2 + 123, b = rate2 + 777;
    s.player.SetTempo(tempo);
    s.player.SetPitch(pitch);
    s.player.Load(Make(rate, 0, a), algorithm);
    // The second carries on the phase, whatever its rate
    s.player.SetNext(Make(rate2, rate == rate2 ? a : std::llround(static_cast<double>(a) * rate2 / rate), b), algorithm, 1.0f);
    s.player.Play();
    s.Pump(300);
    bool ok = Check(log, s.WaitEnd(12), "ended once", 12);
    ok &= Check(log, s.advanced == 1, "advanced once", s.advanced);
    std::vector<float> x = s.Sound();
    const double expect = (static_cast<double>(a) / rate + static_cast<double>(b) / rate2) / (1 + tempo / 100) * out;
    ok &= Check(log, std::fabs(x.size() - expect) < (tempo || pitch ? out * 0.06 : 40), "length off by", x.size() - expect);
    ok &= Check(log, Quiet(x) < 40, "longest quiet", Quiet(x));
    if (allow > 0) ok &= Check(log, Break(x, out) < allow, "break", Break(x, out));
    ok &= Check(log, std::fabs(s.player.Position() - static_cast<double>(b) / rate2) < 0.02, "position at the end",
                s.player.Position());
    return ok;
}

bool Positions(std::string& log, int rate, int rate2) {
    Session s;
    s.player.Load(Make(rate, 0, rate), kSig);
    s.player.SetNext(Make(rate2, 0, rate2 * 2), kSig, 1.0f);
    s.player.Play();
    double before = 0, after = -1, jump = 0;
    bool ok = true;
    for (int i = 0; i < 150; i++) {
        const double p = s.player.Position();
        if (s.advanced == 0) {
            before = p;
        } else {
            if (after < 0) ok &= Check(log, p < 0.06, "position once advanced", p);
            else jump = std::max(jump, std::fabs(p - after));
            after = p;
        }
        s.Pump(10);
    }
    ok &= Check(log, before > 0.95 && before <= 1.0, "last position before", before);
    ok &= Check(log, jump < 0.06, "largest step", jump);
    ok &= Check(log, s.player.Length() == 2.0, "length", s.player.Length());
    // A seek in the second is in its own time
    s.player.Seek(1.5);
    ok &= Check(log, std::fabs(s.player.Position() - 1.5) < 0.05, "position after a seek", s.player.Position());
    ok &= Check(log, s.WaitEnd(3), "ended once", 3);
    return ok;
}

// A seek back while the ring already holds the next track's start: it comes again
bool SeekBack(std::string& log, int rate2) {
    Session s;
    const int out = s.player.MixSampleRate();
    s.player.Load(Make(44100, 0, 44100), kSig);
    s.player.SetNext(Make(rate2, rate2, rate2), kSig, 1.0f);
    s.player.Play();
    while (s.player.Position() < 0.9) s.Pump(2);
    s.player.Seek(0.5);  // (the ring is 200 ms)
    const size_t from = [&] { std::lock_guard<std::mutex> l(s.mutex); return s.heard.size(); }();
    bool ok = Check(log, s.advanced == 0, "not advanced yet", s.advanced);
    ok &= Check(log, s.WaitEnd(4), "ended once", 4);
    ok &= Check(log, s.advanced == 1, "advanced once", s.advanced);
    std::vector<float> x;
    {
        std::lock_guard<std::mutex> l(s.mutex);
        x.assign(s.heard.begin() + from + out / 20, s.heard.end());
    }
    while (!x.empty() && std::fabs(x.back()) < 1e-4f) x.pop_back();
    ok &= Check(log, std::fabs(x.size() / static_cast<double>(out) - 1.45) < 0.05, "seconds after the seek", x.size() / static_cast<double>(out));
    ok &= Check(log, Break(x, out) < (rate2 == 44100 ? 0.002 : 0.1), "break", Break(x, out));
    return ok;
}

bool Clear(std::string& log) {
    Session s;
    s.player.Load(Make(44100, 0, 44100), kSig);
    s.player.SetNext(Make(44100, 0, 44100), kSig, 1.0f);
    s.player.Play();
    while (s.player.Position() < 0.9) s.Pump(2);
    bool ok = Check(log, s.player.ClearNext(), "cleared with its start in the ring", 1);
    ok &= Check(log, s.WaitEnd(2), "ended once", 2);
    ok &= Check(log, s.nexts == 0, "never went on", s.nexts);
    const double seconds = s.Sound().size() / static_cast<double>(s.player.MixSampleRate());
    ok &= Check(log, std::fabs(seconds - 1.0) < 0.05, "seconds heard", seconds);
    return ok;
}

// Given only once the first is all in the ring
bool Late(std::string& log) {
    Session s;
    s.player.Load(Make(44100, 0, 44100), kSig);
    s.player.Play();
    while (s.player.Position() < 0.93) s.Pump(1);
    s.player.SetNext(Make(44100, 44100, 44100), kSig, 1.0f);
    bool ok = Check(log, s.WaitEnd(3), "ended once", 3);
    ok &= Check(log, s.advanced == 1, "advanced", s.advanced);
    std::vector<float> x = s.Sound();
    ok &= Check(log, Quiet(x) < 40, "longest quiet", Quiet(x));
    ok &= Check(log, std::fabs(x.size() - 2.0 * s.player.MixSampleRate()) < 60, "frames off by", x.size() - 2.0 * s.player.MixSampleRate());
    return ok;
}

// Tracks shorter than the ring, each queued as the one before is heard
bool Short(std::string& log) {
    Session s;
    int64_t at = 0;
    int left = 12;
    auto piece = [&]() { auto t = Make(44100, at, 5000); at += 5000; return t; };
    s.player.Load(piece(), kSig);
    s.player.SetNext(piece(), kSig, 1.0f);
    s.OnNext([&]() {
        if (!s.player.AdvanceToNext()) return;
        s.advanced++;
        if (left-- > 1) s.player.SetNext(piece(), kSig, 1.0f);
    });
    s.player.Play();
    bool ok = Check(log, s.WaitEnd(5), "ended once", 5);
    ok &= Check(log, s.advanced == 12, "advanced", s.advanced);
    std::vector<float> x = s.Sound();
    ok &= Check(log, Quiet(x) < 40, "longest quiet", Quiet(x));
    const double expect = 13 * 5000.0 / 44100 * s.player.MixSampleRate();
    ok &= Check(log, std::fabs(x.size() - expect) < 300, "frames off by", x.size() - expect);
    return ok;
}

// Each track's own gain changes at the join, not when the UI hears of it
bool Gain(std::string& log) {
    Session s;
    s.player.Load(Make(44100, 0, 44100), kSig);
    s.player.SetTrackGain(1.0f);
    s.player.SetNext(Make(44100, 44100, 44100), kSig, 0.25f);
    s.OnNext([&]() {
        std::this_thread::sleep_for(std::chrono::milliseconds(200));  // a slow UI
        if (s.player.AdvanceToNext()) s.advanced++;
    });
    s.player.Play();
    bool ok = Check(log, s.WaitEnd(4), "ended once", 4);
    std::vector<float> x = s.Sound();
    const int out = s.player.MixSampleRate();
    auto peak = [&](double a, double b) {
        float p = 0;
        for (size_t i = static_cast<size_t>(a * out); i < static_cast<size_t>(b * out); i++) p = std::max(p, std::fabs(x[i]));
        return p;
    };
    ok &= Check(log, std::fabs(peak(0.95, 0.997) - 0.5) < 0.01, "level up to the join", peak(0.95, 0.997));
    ok &= Check(log, std::fabs(peak(1.02, 1.9) - 0.125) < 0.005, "level after it", peak(1.02, 1.9));
    return ok;
}

bool Reverse(std::string& log) {
    Session s;
    s.player.Load(Make(44100, 0, 44100), kSig);
    s.player.SetNext(Make(44100, 0, 44100), kSig, 1.0f);
    s.player.Seek(0.5);
    s.player.SetReverse(true);
    s.player.Play();
    bool ok = Check(log, s.WaitEnd(3), "ended once, at the start", 3);
    ok &= Check(log, s.nexts == 0, "nothing followed", s.nexts);
    return ok;
}

// Seeks, pauses, queueing and clearing at every moment around the join
bool Stress(std::string& log, unsigned seed) {
    Session s;
    srand(seed);
    int loads = 0;
    auto until = std::chrono::steady_clock::now() + std::chrono::seconds(12);
    const int rates[] = {44100, 44100, 48000, 22050};
    while (std::chrono::steady_clock::now() < until) {
        s.player.Load(Make(rates[rand() % 4], 0, 8000 + rand() % 12000), kSig);
        loads++;
        s.player.SetTempo(rand() % 3 ? 0.0f : 30.0f);
        s.player.SetNext(Make(rates[rand() % 4], 0, 3000 + rand() % 30000), kSig, 0.5f);
        s.player.Play();
        for (int i = 0; i < 12; i++) {
            s.Pump(rand() % 50);
            switch (rand() % 9) {
                case 0: s.player.Seek(s.player.Length() * (rand() % 100) / 100.0); break;
                case 1: s.player.Pause(); s.player.SetPitch(static_cast<float>(rand() % 3)); s.player.Play(); break;
                case 2: s.player.ClearNext(); break;
                case 3: s.player.SetNext(Make(rates[rand() % 4], 0, 1000 + rand() % 20000), kSig, 1.0f); break;
                case 4: s.player.AdvanceToNext(); break;
                case 5: s.player.StartScrub(rand() % 2 ? audio::ScrubStyle::Tape : audio::ScrubStyle::Spring, rand() % 2 ? 1 : -1, 4); break;
                case 6: s.player.StopScrub(); break;
                case 7: s.player.SetReverse(rand() % 2); break;
                default: s.player.TapeStop(); break;
            }
            const double p = s.player.Position();
            if (p < 0 || p > s.player.Length() + 0.001) return Check(log, false, "position out of range", p);
        }
    }
    return Check(log, loads > 5, "loads", loads);
}

}  // namespace

int main(int argc, char** argv) {
    setenv("FASTPLAY_NULL_AUDIO", "1", 1);
    fpe::StartEventThread();
    // Files given: played one into the next (pieces of one 441 Hz tone)
    if (argc > 1) {
        Session s;
        std::wstring error;
        auto open = [&](const char* p) { return audio::OpenDecoder(std::wstring(p, p + strlen(p)), error); };
        s.player.Load(open(argv[1]), kSig);
        s.player.SetNext(open(argv[2]), kSig, 1.0f);
        s.player.Play();
        s.WaitEnd(10);
        std::vector<float> x = s.Sound();
        const int out = s.player.MixSampleRate();
        size_t where = 0;
        const int quiet = Quiet(x, &where);
        printf("%s: %zu frames, longest quiet %d (to frame %zu), break %.5f\n", argv[1], x.size(), quiet, where,
               Break(x, out, 4000));
        return Quiet(x) < 40 ? 0 : 1;
    }
    const auto speedy = TempoAlgorithm::Speedy;
    std::vector<std::pair<const char*, Test>> tests = {
        {"same rate as the device", [](auto& l) { return Pieces(l, 48000, 48000, 0, 0, kSig, 0.0005); }},
        {"same rate, resampled", [](auto& l) { return Pieces(l, 44100, 44100, 0, 0, kSig, 0.0005); }},
        {"different rates", [](auto& l) { return Pieces(l, 44100, 48000, 0, 0, kSig, 0.1); }},
        {"Signalsmith at +25%", [](auto& l) { return Pieces(l, 44100, 44100, 25, 0, kSig, 0); }},
        {"Speedy at +25%", [speedy](auto& l) { return Pieces(l, 44100, 44100, 25, 0, speedy, 0); }},
        {"different rates at +25%", [](auto& l) { return Pieces(l, 44100, 48000, 25, 0, kSig, 0); }},
        {"positions", [](auto& l) { return Positions(l, 44100, 44100); }},
        {"positions, different rates", [](auto& l) { return Positions(l, 44100, 48000); }},
        {"seek back", [](auto& l) { return SeekBack(l, 44100); }},
        {"seek back, different rates", [](auto& l) { return SeekBack(l, 48000); }},
        {"next cleared", Clear},
        {"next given late", Late},
        {"short tracks", Short},
        {"track gain", Gain},
        {"reverse", Reverse},
        {"anything at any moment", [](auto& l) { return Stress(l, 1); }},
        {"anything at any moment (2)", [](auto& l) { return Stress(l, 2); }},
    };
    // Each has a player and device of its own: all at once
    std::vector<std::string> logs(tests.size());
    std::vector<std::future<bool>> results;
    for (size_t i = 0; i < tests.size(); i++) {
        results.push_back(std::async(std::launch::async, [&, i]() { return tests[i].second(logs[i]); }));
    }
    bool ok = true;
    for (size_t i = 0; i < tests.size(); i++) {
        const bool passed = results[i].get();
        ok &= passed;
        printf("%s: %s\n%s", tests[i].first, passed ? "passed" : "FAILED", logs[i].c_str());
    }
    printf(ok ? "All passed\n" : "FAILED\n");
    fpe::StopEventThread();
    return ok ? 0 : 1;
}
