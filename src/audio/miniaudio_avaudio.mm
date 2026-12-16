// A miniaudio backend for the Apple Watch. watchOS has no AudioToolbox, so none
// of miniaudio's Core Audio backend (an AudioUnit); it does have AVAudioEngine,
// and this plays through it: one output, "the watch's", fed by an
// AVAudioSourceNode whose render block asks miniaudio for the frames, as Core
// Audio's render callback would. The audio session is set up here as miniaudio's
// own iOS code sets it up there.

#include <TargetConditionals.h>
#if TARGET_OS_WATCH

#import <AVFAudio/AVFAudio.h>

#include "miniaudio.h"

#include <algorithm>
#include <cstring>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <vector>

@interface FPAVOutput : NSObject
@property(nonatomic, strong) AVAudioEngine* engine;
@property(nonatomic, strong) AVAudioSourceNode* source;
@end

@implementation FPAVOutput
@end

namespace {

// miniaudio gives a custom backend nowhere of its own in ma_device, so the
// outputs are found by their device.
std::mutex g_outputsMutex;
std::unordered_map<ma_device*, FPAVOutput*> g_outputs;

FPAVOutput* OutputFor(ma_device* device) {
    std::lock_guard<std::mutex> lock(g_outputsMutex);
    auto it = g_outputs.find(device);
    return it == g_outputs.end() ? nil : it->second;
}

// Frames handed over per call to miniaudio, at most (render calls bigger than
// this are filled in parts)
constexpr ma_uint32 kChunkFrames = 1024;

ma_result ContextInit(ma_context*, const ma_context_config* config, ma_backend_callbacks*) {
    @autoreleasepool {
        AVAudioSession* session = AVAudioSession.sharedInstance;
        if (config->coreaudio.sessionCategory != ma_ios_session_category_none) {
            // A player's session, as on the iPhone (ma_ios_session_category_playback)
            [session setCategory:AVAudioSessionCategoryPlayback
                     withOptions:config->coreaudio.sessionCategoryOptions
                           error:nil];
        }
        if (!config->coreaudio.noAudioSessionActivate) [session setActive:YES error:nil];
    }
    return MA_SUCCESS;
}

ma_result ContextUninit(ma_context*) {
    return MA_SUCCESS;
}

void FillInfo(ma_device_info* info) {
    std::memset(info, 0, sizeof(*info));
    info->id.custom.i = 0;
    std::strncpy(info->name, "Apple Watch", sizeof(info->name) - 1);
    info->isDefault = MA_TRUE;
    info->nativeDataFormatCount = 1;
    info->nativeDataFormats[0].format = ma_format_f32;
    info->nativeDataFormats[0].channels = 0;    // any
    info->nativeDataFormats[0].sampleRate = 0;  // any
}

ma_result EnumerateDevices(ma_context* context, ma_enum_devices_callback_proc callback, void* userData) {
    ma_device_info info;
    FillInfo(&info);
    callback(context, ma_device_type_playback, &info, userData);
    return MA_SUCCESS;
}

ma_result GetDeviceInfo(ma_context*, ma_device_type type, const ma_device_id*, ma_device_info* info) {
    if (type != ma_device_type_playback) return MA_NO_DEVICE;
    FillInfo(info);
    return MA_SUCCESS;
}

ma_result DeviceInit(ma_device* device, const ma_device_config* config, ma_device_descriptor* playback,
                     ma_device_descriptor*) {
    if (config->deviceType != ma_device_type_playback) return MA_DEVICE_TYPE_NOT_SUPPORTED;
    @autoreleasepool {
        FPAVOutput* output = [FPAVOutput new];
        output.engine = [AVAudioEngine new];
        AVAudioOutputNode* outputNode = output.engine.outputNode;
        double rate = [outputNode outputFormatForBus:0].sampleRate;
        if (rate <= 0) rate = AVAudioSession.sharedInstance.sampleRate;
        if (rate <= 0) rate = 48000;
        const ma_uint32 channels = playback->channels > 0 ? playback->channels : 2;

        // The node's format is the standard one (non-interleaved floats); miniaudio
        // fills interleaved frames, which the block spreads over the channels.
        AVAudioFormat* format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate channels:channels];
        if (!format) return MA_FORMAT_NOT_SUPPORTED;
        auto scratch = std::make_shared<std::vector<float>>(static_cast<size_t>(kChunkFrames) * channels);
        output.source = [[AVAudioSourceNode alloc] initWithFormat:format
            renderBlock:^OSStatus(BOOL* isSilence, const AudioTimeStamp*, AVAudioFrameCount frameCount,
                                  AudioBufferList* buffers) {
                float* interleaved = scratch->data();
                const UInt32 bufferCount = buffers->mNumberBuffers;
                AVAudioFrameCount done = 0;
                while (done < frameCount) {
                    const ma_uint32 n = std::min<ma_uint32>(kChunkFrames, frameCount - done);
                    ma_device_handle_backend_data_callback(device, interleaved, nullptr, n);
                    for (UInt32 ch = 0; ch < bufferCount && ch < channels; ch++) {
                        float* out = static_cast<float*>(buffers->mBuffers[ch].mData) + done;
                        for (ma_uint32 f = 0; f < n; f++) out[f] = interleaved[f * channels + ch];
                    }
                    done += n;
                }
                *isSilence = NO;
                return noErr;
            }];
        [output.engine attachNode:output.source];
        [output.engine connect:output.source to:output.engine.mainMixerNode format:format];
        [output.engine prepare];

        playback->format = ma_format_f32;
        playback->channels = channels;
        playback->sampleRate = static_cast<ma_uint32>(rate);
        ma_channel_map_init_standard(ma_standard_channel_map_default, playback->channelMap,
                                     MA_MAX_CHANNELS, channels);
        playback->periodSizeInFrames = 512;
        playback->periodCount = 2;

        std::lock_guard<std::mutex> lock(g_outputsMutex);
        g_outputs[device] = output;
    }
    return MA_SUCCESS;
}

ma_result DeviceUninit(ma_device* device) {
    FPAVOutput* output;
    {
        std::lock_guard<std::mutex> lock(g_outputsMutex);
        auto it = g_outputs.find(device);
        if (it == g_outputs.end()) return MA_SUCCESS;
        output = it->second;
        g_outputs.erase(it);
    }
    [output.engine stop];
    return MA_SUCCESS;
}

ma_result DeviceStart(ma_device* device) {
    FPAVOutput* output = OutputFor(device);
    if (!output) return MA_INVALID_OPERATION;
    NSError* error = nil;
    if (![output.engine startAndReturnError:&error]) {
        NSLog(@"FastPlay: the audio engine did not start: %@", error);
        return MA_FAILED_TO_START_BACKEND_DEVICE;
    }
    return MA_SUCCESS;
}

ma_result DeviceStop(ma_device* device) {
    FPAVOutput* output = OutputFor(device);
    if (output) [output.engine pause];
    return MA_SUCCESS;
}

}  // namespace

ma_backend_callbacks FastPlayWatchAudioBackend() {
    ma_backend_callbacks callbacks{};
    callbacks.onContextInit = ContextInit;
    callbacks.onContextUninit = ContextUninit;
    callbacks.onContextEnumerateDevices = EnumerateDevices;
    callbacks.onContextGetDeviceInfo = GetDeviceInfo;
    callbacks.onDeviceInit = DeviceInit;
    callbacks.onDeviceUninit = DeviceUninit;
    callbacks.onDeviceStart = DeviceStart;
    callbacks.onDeviceStop = DeviceStop;
    return callbacks;
}

#endif  // TARGET_OS_WATCH
