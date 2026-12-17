// Mikan iOS audio: AVAudioEngine output through the DRC ring buffer, and
// AVAudioEngine microphone input for the 3DS mic service.
#import <AVFoundation/AVFoundation.h>

#include <atomic>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <vector>

#include "MKAudioDRC.h"
#include "audio_core/input.h"
#include "audio_core/sink.h"
#include "common/common_types.h"

namespace Core {
class System;
}
namespace AudioCore {
namespace {

constexpr double kDSPRate = 32728.0;

double PreferredOutputRate() {
    AVAudioSession* session = AVAudioSession.sharedInstance;
    [session setCategory:AVAudioSessionCategoryPlayAndRecord
                    mode:AVAudioSessionModeDefault
                 options:AVAudioSessionCategoryOptionDefaultToSpeaker |
                         AVAudioSessionCategoryOptionAllowBluetoothA2DP
                   error:nil];
    [session setPreferredSampleRate:48000 error:nil];
    [session setPreferredIOBufferDuration:0.005 error:nil];
    [session setActive:YES error:nil];
    return session.sampleRate > 0 ? session.sampleRate : 48000.0;
}

class MikanSink final : public Sink {
public:
    MikanSink() : outputRate(PreferredOutputRate()), drc(kDSPRate, outputRate, 32728) {
        AVAudioSession* session = AVAudioSession.sharedInstance;
        BOOL bluetooth = NO;
        for (AVAudioSessionPortDescription* port in session.currentRoute.outputs) {
            if ([port.portType isEqualToString:AVAudioSessionPortBluetoothA2DP] ||
                [port.portType isEqualToString:AVAudioSessionPortAirPlay])
                bluetooth = YES;
        }
        drc.SetRouteLatencyHint(bluetooth);

        // Planar (non-interleaved) float32 is the format AVAudioEngine's
        // mixer accepts; interleaved throws NSOSStatusErrorDomain -10868
        // on connect. Never let audio setup crash the game: on failure the
        // sink stays silent.
        @try {
            engine = [AVAudioEngine new];
            AVAudioFormat* format = [[AVAudioFormat alloc]
                initStandardFormatWithSampleRate:outputRate channels:2];
            auto* drcPtr = &drc;
            auto* pausedPtr = &paused;
            sourceNode = [[AVAudioSourceNode alloc]
                initWithFormat:format
                   renderBlock:^OSStatus(BOOL* isSilence, const AudioTimeStamp* timestamp,
                                         AVAudioFrameCount frameCount,
                                         AudioBufferList* outputData) {
                       float* left = static_cast<float*>(outputData->mBuffers[0].mData);
                       float* right = outputData->mNumberBuffers > 1
                                          ? static_cast<float*>(outputData->mBuffers[1].mData)
                                          : left;
                       if (pausedPtr->load()) {
                           std::memset(left, 0, frameCount * sizeof(float));
                           if (right != left)
                               std::memset(right, 0, frameCount * sizeof(float));
                           *isSilence = YES;
                           return noErr;
                       }
                       drcPtr->PullPlanar(left, right, frameCount);
                       return noErr;
                   }];
            [engine attachNode:sourceNode];
            [engine connect:sourceNode to:engine.mainMixerNode format:format];
            [engine prepare];
            [engine startAndReturnError:nil];
            // Phone calls / Siri / route changes stop the engine; restart
            // it when the interruption ends so sound returns without
            // relaunching the game.
            auto* selfPtr = this;
            interruptionObserver = [NSNotificationCenter.defaultCenter
                addObserverForName:AVAudioSessionInterruptionNotification
                            object:nil
                             queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification* note) {
                            NSNumber* type = note.userInfo[AVAudioSessionInterruptionTypeKey];
                            if (type.unsignedIntegerValue ==
                                AVAudioSessionInterruptionTypeEnded) {
                                [AVAudioSession.sharedInstance setActive:YES error:nil];
                                if (selfPtr->engine && !selfPtr->engine.isRunning)
                                    [selfPtr->engine startAndReturnError:nil];
                            }
                        }];
            routeObserver = [NSNotificationCenter.defaultCenter
                addObserverForName:AVAudioSessionRouteChangeNotification
                            object:nil
                             queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification* note) {
                            if (selfPtr->engine && !selfPtr->engine.isRunning) {
                                [AVAudioSession.sharedInstance setActive:YES error:nil];
                                [selfPtr->engine startAndReturnError:nil];
                            }
                        }];
        } @catch (NSException*) {
            engine = nil;
            sourceNode = nil;
        }
    }
    ~MikanSink() override {
        if (interruptionObserver)
            [NSNotificationCenter.defaultCenter removeObserver:interruptionObserver];
        if (routeObserver)
            [NSNotificationCenter.defaultCenter removeObserver:routeObserver];
        [engine stop];
    }

    unsigned int GetNativeSampleRate() const override {
        return static_cast<unsigned int>(kDSPRate);
    }
    void SetCallback(std::function<void(s16*, std::size_t)>) override {}
    bool ImmediateSubmission() override { return true; }
    void PushSamples(const void* data, std::size_t num_samples) override {
        const s16* in = static_cast<const s16*>(data);
        // Convert in chunks on the stack; no allocation on the emu thread.
        float buffer[1024 * 2];
        while (num_samples > 0) {
            const std::size_t chunk = num_samples < 1024 ? num_samples : 1024;
            for (std::size_t i = 0; i < chunk * 2; ++i) buffer[i] = in[i] / 32768.0f;
            drc.Push(buffer, chunk);
            in += chunk * 2;
            num_samples -= chunk;
        }
    }
    void SetPaused(bool paused_) override { paused = paused_; }

private:
    double outputRate;
    mikan::AudioDRC drc;
    std::atomic<bool> paused{false};
    AVAudioEngine* engine = nil;
    AVAudioSourceNode* sourceNode = nil;
    id interruptionObserver = nil;
    id routeObserver = nil;
};

class MikanInput final : public Input {
public:
    ~MikanInput() override { StopSampling(); }

    void StartSampling(const InputParameters& params) override {
        parameters = params;
        if (engine) return;
        engine = [AVAudioEngine new];
        AVAudioInputNode* input = engine.inputNode;
        AVAudioFormat* format = [input outputFormatForBus:0];
        inputRate = format.sampleRate > 0 ? format.sampleRate : 48000.0;
        auto* self = this;
        [input installTapOnBus:0
                    bufferSize:1024
                        format:format
                         block:^(AVAudioPCMBuffer* buffer, AVAudioTime* when) {
                             self->OnBuffer(buffer);
                         }];
        @try {
            [engine prepare];
            sampling = [engine startAndReturnError:nil];
        } @catch (NSException*) {
            sampling = false;
        }
    }
    void StopSampling() override {
        if (engine) {
            [engine.inputNode removeTapOnBus:0];
            [engine stop];
            engine = nil;
        }
        sampling = false;
    }
    bool IsSampling() override { return sampling; }
    void AdjustSampleRate(u32 sample_rate) override { parameters.sample_rate = sample_rate; }

    Samples Read() override {
        // ~16 samples per call at the requested rate/format.
        const std::size_t count = 16;
        Samples out;
        out.reserve(count * parameters.sample_size);
        std::lock_guard lock(mutex);
        for (std::size_t i = 0; i < count; ++i) {
            float value = 0.0f;
            if (!queue.empty()) {
                value = queue.front();
                queue.pop_front();
            }
            if (parameters.sample_size == 2) {
                s16 sample = static_cast<s16>(value * 32767.0f);
                if (parameters.sign == Signedness::Unsigned)
                    sample = static_cast<s16>(sample + 32768);
                out.push_back(static_cast<u8>(sample & 0xFF));
                out.push_back(static_cast<u8>((sample >> 8) & 0xFF));
            } else {
                int sample = static_cast<int>(value * 127.0f);
                if (parameters.sign == Signedness::Unsigned) sample += 128;
                out.push_back(static_cast<u8>(sample & 0xFF));
            }
        }
        return out;
    }

private:
    void OnBuffer(AVAudioPCMBuffer* buffer) {
        if (!buffer.floatChannelData || buffer.frameLength == 0) return;
        const float* channel = buffer.floatChannelData[0];
        const double targetRate = parameters.sample_rate ? parameters.sample_rate : 16360.0;
        const double step = inputRate / targetRate;
        std::lock_guard lock(mutex);
        for (double pos = phase; pos < buffer.frameLength; pos += step) {
            queue.push_back(channel[static_cast<std::size_t>(pos)]);
            phase = pos - buffer.frameLength;
        }
        while (queue.size() > 16384) queue.pop_front();
    }

    AVAudioEngine* engine = nil;
    bool sampling = false;
    double inputRate = 48000.0;
    double phase = 0.0;
    std::mutex mutex;
    std::deque<float> queue;
};

} // namespace

std::unique_ptr<Sink> CreateMikanSink(std::string_view) {
    return std::make_unique<MikanSink>();
}
std::unique_ptr<Input> CreateMikanInput(Core::System&, std::string_view) {
    return std::make_unique<MikanInput>();
}

} // namespace AudioCore
