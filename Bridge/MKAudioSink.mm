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
    // Shared so the AVAudioEngine render block and notification
    // observers never touch freed memory: the core destroys and
    // recreates the sink on every state load, while render/observer
    // callbacks can still be in flight.
    struct State {
        mikan::AudioDRC drc;
        std::atomic<bool> paused{false};
        AVAudioEngine* engine = nil;
        explicit State(double rate) : drc(kDSPRate, rate, 32728) {}
    };
    double outputRate;
    std::shared_ptr<State> state;

public:
    MikanSink() : outputRate(PreferredOutputRate()), state(std::make_shared<State>(outputRate)) {
        AVAudioSession* session = AVAudioSession.sharedInstance;
        BOOL bluetooth = NO;
        for (AVAudioSessionPortDescription* port in session.currentRoute.outputs) {
            if ([port.portType isEqualToString:AVAudioSessionPortBluetoothA2DP] ||
                [port.portType isEqualToString:AVAudioSessionPortAirPlay])
                bluetooth = YES;
        }
        state->drc.SetRouteLatencyHint(bluetooth);

        // Planar (non-interleaved) float32 is the format AVAudioEngine's
        // mixer accepts; interleaved throws NSOSStatusErrorDomain -10868
        // on connect. Never let audio setup crash the game: on failure the
        // sink stays silent.
        @try {
            engine = [AVAudioEngine new];
            state->engine = engine;
            AVAudioFormat* format = [[AVAudioFormat alloc]
                initStandardFormatWithSampleRate:outputRate channels:2];
            auto st = state;
            sourceNode = [[AVAudioSourceNode alloc]
                initWithFormat:format
                   renderBlock:^OSStatus(BOOL* isSilence, const AudioTimeStamp* timestamp,
                                         AVAudioFrameCount frameCount,
                                         AudioBufferList* outputData) {
                       float* left = static_cast<float*>(outputData->mBuffers[0].mData);
                       float* right = outputData->mNumberBuffers > 1
                                          ? static_cast<float*>(outputData->mBuffers[1].mData)
                                          : left;
                       if (st->paused.load()) {
                           std::memset(left, 0, frameCount * sizeof(float));
                           if (right != left)
                               std::memset(right, 0, frameCount * sizeof(float));
                           *isSilence = YES;
                           return noErr;
                       }
                       st->drc.PullPlanar(left, right, frameCount);
                       return noErr;
                   }];
            [engine attachNode:sourceNode];
            [engine connect:sourceNode to:engine.mainMixerNode format:format];
            [engine prepare];
            [engine startAndReturnError:nil];
            // Phone calls / Siri / route changes stop the engine; restart
            // it when the interruption ends so sound returns without
            // relaunching the game.
            auto st2 = state;
            interruptionObserver = [NSNotificationCenter.defaultCenter
                addObserverForName:AVAudioSessionInterruptionNotification
                            object:nil
                             queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification* note) {
                            NSNumber* type = note.userInfo[AVAudioSessionInterruptionTypeKey];
                            if (type.unsignedIntegerValue ==
                                AVAudioSessionInterruptionTypeEnded) {
                                [AVAudioSession.sharedInstance setActive:YES error:nil];
                                if (st2->engine && !st2->engine.isRunning)
                                    [st2->engine startAndReturnError:nil];
                            }
                        }];
            routeObserver = [NSNotificationCenter.defaultCenter
                addObserverForName:AVAudioSessionRouteChangeNotification
                            object:nil
                             queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification* note) {
                            if (st2->engine && !st2->engine.isRunning) {
                                [AVAudioSession.sharedInstance setActive:YES error:nil];
                                [st2->engine startAndReturnError:nil];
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
        state->paused = true;
        [engine stop];
        state->engine = nil;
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
            state->drc.Push(buffer, chunk);
            in += chunk * 2;
            num_samples -= chunk;
        }
    }
    void SetPaused(bool paused_) override { state->paused = paused_; }

private:
    AVAudioEngine* engine = nil;
    AVAudioSourceNode* sourceNode = nil;
    id interruptionObserver = nil;
    id routeObserver = nil;
};

class MikanInput final : public Input {
    struct State {
        std::mutex mutex;
        std::deque<float> queue;
        double phase = 0.0;
        double inputRate = 48000.0;
        InputParameters parameters{};
    };
    std::shared_ptr<State> state = std::make_shared<State>();

public:
    ~MikanInput() override { StopSampling(); }

    void StartSampling(const InputParameters& params) override {
        state->parameters = params;
        if (engine) return;
        engine = [AVAudioEngine new];
        AVAudioInputNode* input = engine.inputNode;
        AVAudioFormat* format = [input outputFormatForBus:0];
        state->inputRate = format.sampleRate > 0 ? format.sampleRate : 48000.0;
        auto st = state;
        [input installTapOnBus:0
                    bufferSize:1024
                        format:format
                         block:^(AVAudioPCMBuffer* buffer, AVAudioTime* when) {
                             OnBuffer(st, buffer);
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
    void AdjustSampleRate(u32 sample_rate) override { state->parameters.sample_rate = sample_rate; }

    Samples Read() override {
        // ~16 samples per call at the requested rate/format.
        const std::size_t count = 16;
        Samples out;
        out.reserve(count * state->parameters.sample_size);
        std::lock_guard lock(state->mutex);
        for (std::size_t i = 0; i < count; ++i) {
            float value = 0.0f;
            if (!state->queue.empty()) {
                value = state->queue.front();
                state->queue.pop_front();
            }
            if (state->parameters.sample_size == 2) {
                s16 sample = static_cast<s16>(value * 32767.0f);
                if (state->parameters.sign == Signedness::Unsigned)
                    sample = static_cast<s16>(sample + 32768);
                out.push_back(static_cast<u8>(sample & 0xFF));
                out.push_back(static_cast<u8>((sample >> 8) & 0xFF));
            } else {
                int sample = static_cast<int>(value * 127.0f);
                if (state->parameters.sign == Signedness::Unsigned) sample += 128;
                out.push_back(static_cast<u8>(sample & 0xFF));
            }
        }
        return out;
    }

private:
    static void OnBuffer(const std::shared_ptr<State>& st, AVAudioPCMBuffer* buffer) {
        if (!buffer.floatChannelData || buffer.frameLength == 0) return;
        const float* channel = buffer.floatChannelData[0];
        const double targetRate = st->parameters.sample_rate ? st->parameters.sample_rate : 16360.0;
        const double step = st->inputRate / targetRate;
        std::lock_guard lock(st->mutex);
        for (double pos = st->phase; pos < buffer.frameLength; pos += step) {
            st->queue.push_back(channel[static_cast<std::size_t>(pos)]);
            st->phase = pos - buffer.frameLength;
        }
        while (st->queue.size() > 16384) st->queue.pop_front();
    }

    AVAudioEngine* engine = nil;
    bool sampling = false;
};

} // namespace

std::unique_ptr<Sink> CreateMikanSink(std::string_view) {
    return std::make_unique<MikanSink>();
}
std::unique_ptr<Input> CreateMikanInput(Core::System&, std::string_view) {
    return std::make_unique<MikanInput>();
}

} // namespace AudioCore
