// Mikan audio output: lock-free ring buffer + dynamic rate control (DRC).
//
// The emulation thread pushes interleaved stereo float samples at the 3DS
// DSP rate (~32728 Hz). The CoreAudio render callback pulls at the device
// rate (48000 Hz) through a resampler whose ratio is continuously modulated
// by ring-buffer occupancy (RetroArch-style DRC, +/-0.5% max), which absorbs
// the 59.83Hz-vs-60Hz clock difference and small frame-time jitter instead
// of crackling. The target buffer adapts: 64ms initially, growing toward
// 128ms after underruns and relaxing back when stable. No user settings.
//
// The render path performs no allocation, locking, logging, or I/O.
#pragma once

#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

namespace mikan {

class AudioDRC {
public:
    static constexpr double kMaxRatioDeviation = 0.005; // +/-0.5%

    AudioDRC(double inputRate, double outputRate, std::size_t capacityFrames)
        : inputRate_(inputRate), outputRate_(outputRate),
          capacity_(capacityFrames), ring_(capacityFrames * 2, 0.0f) {}

    // Producer (emulation thread). Returns frames accepted.
    std::size_t Push(const float* interleaved, std::size_t frames) {
        const std::size_t write = writePos_.load(std::memory_order_relaxed);
        const std::size_t read = readPos_.load(std::memory_order_acquire);
        const std::size_t used = write - read;
        const std::size_t freeFrames = capacity_ - used;
        const std::size_t accept = frames < freeFrames ? frames : freeFrames;
        for (std::size_t i = 0; i < accept; ++i) {
            const std::size_t idx = ((write + i) % capacity_) * 2;
            ring_[idx] = interleaved[i * 2];
            ring_[idx + 1] = interleaved[i * 2 + 1];
        }
        writePos_.store(write + accept, std::memory_order_release);
        if (accept < frames) overruns_.fetch_add(1, std::memory_order_relaxed);
        return accept;
    }

    // Consumer (audio render callback). Always fills `frames` output frames;
    // on underrun it fades to silence rather than repeating stale samples.
    void Pull(float* interleaved, std::size_t frames) {
        const double occupancy = OccupancyRatio();
        // Proportional control toward 50% occupancy of the adaptive target.
        const double error = occupancy - 0.5;
        double deviation = error * 0.01; // full error -> 0.5% at |error|=0.5
        if (deviation > kMaxRatioDeviation) deviation = kMaxRatioDeviation;
        if (deviation < -kMaxRatioDeviation) deviation = -kMaxRatioDeviation;
        // More buffered audio -> consume slightly faster (ratio up).
        const double step = (inputRate_ / outputRate_) * (1.0 + deviation);

        const std::size_t write = writePos_.load(std::memory_order_acquire);
        std::size_t read = readPos_.load(std::memory_order_relaxed);
        bool underrun = false;
        for (std::size_t i = 0; i < frames; ++i) {
            const double pos = static_cast<double>(read) + phase_;
            const std::size_t base = static_cast<std::size_t>(pos);
            if (base + 1 >= write) {
                underrun = true;
                // Fade out the remainder to avoid a click.
                const float fade = 1.0f - static_cast<float>(i) / static_cast<float>(frames);
                interleaved[i * 2] *= fade;
                interleaved[i * 2 + 1] *= fade;
                continue;
            }
            const float frac = static_cast<float>(pos - static_cast<double>(base));
            const std::size_t a = (base % capacity_) * 2;
            const std::size_t b = ((base + 1) % capacity_) * 2;
            interleaved[i * 2] = ring_[a] + (ring_[b] - ring_[a]) * frac;
            interleaved[i * 2 + 1] = ring_[a + 1] + (ring_[b + 1] - ring_[a + 1]) * frac;
            phase_ += step;
            const std::size_t advance = static_cast<std::size_t>(phase_);
            phase_ -= static_cast<double>(advance);
            read += advance;
        }
        readPos_.store(read, std::memory_order_release);
        if (underrun) {
            underruns_.fetch_add(1, std::memory_order_relaxed);
            GrowTarget();
        } else {
            RelaxTarget();
        }
    }

    // Planar variant: writes L/R directly, no temp buffer or deinterleave
    // pass on the render thread.
    void PullPlanar(float* left, float* right, std::size_t frames) {
        const double occupancy = OccupancyRatio();
        const double error = occupancy - 0.5;
        double deviation = error * 0.01;
        if (deviation > kMaxRatioDeviation) deviation = kMaxRatioDeviation;
        if (deviation < -kMaxRatioDeviation) deviation = -kMaxRatioDeviation;
        const double step = (inputRate_ / outputRate_) * (1.0 + deviation);
        const std::size_t write = writePos_.load(std::memory_order_acquire);
        std::size_t read = readPos_.load(std::memory_order_relaxed);
        bool underrun = false;
        float lastL = 0.0f, lastR = 0.0f;
        for (std::size_t i = 0; i < frames; ++i) {
            const double pos = static_cast<double>(read) + phase_;
            const std::size_t base = static_cast<std::size_t>(pos);
            if (base + 1 >= write) {
                underrun = true;
                const float fade = 1.0f - static_cast<float>(i) / static_cast<float>(frames);
                left[i] = lastL * fade;
                right[i] = lastR * fade;
                continue;
            }
            const float frac = static_cast<float>(pos - static_cast<double>(base));
            const std::size_t a = (base % capacity_) * 2;
            const std::size_t b = ((base + 1) % capacity_) * 2;
            lastL = ring_[a] + (ring_[b] - ring_[a]) * frac;
            lastR = ring_[a + 1] + (ring_[b + 1] - ring_[a + 1]) * frac;
            left[i] = lastL;
            right[i] = lastR;
            phase_ += step;
            const std::size_t advance = static_cast<std::size_t>(phase_);
            phase_ -= static_cast<double>(advance);
            read += advance;
        }
        readPos_.store(read, std::memory_order_release);
        if (underrun) {
            underruns_.fetch_add(1, std::memory_order_relaxed);
            GrowTarget();
        } else {
            RelaxTarget();
        }
    }

    double OccupancyRatio() const {
        const std::size_t used =
            writePos_.load(std::memory_order_acquire) -
            readPos_.load(std::memory_order_acquire);
        const double targetFrames = targetMs_.load(std::memory_order_relaxed) *
                                    inputRate_ / 1000.0;
        if (targetFrames <= 0) return 0.5;
        double ratio = static_cast<double>(used) / targetFrames;
        if (ratio > 1.0) ratio = 1.0;
        return ratio;
    }

    double TargetBufferMs() const { return targetMs_.load(std::memory_order_relaxed); }
    std::uint64_t Underruns() const { return underruns_.load(std::memory_order_relaxed); }
    std::uint64_t Overruns() const { return overruns_.load(std::memory_order_relaxed); }

    // Call when the audio route changes (Bluetooth/AirPlay connect etc.):
    // start from a larger buffer because the path itself adds latency.
    void SetRouteLatencyHint(bool highLatencyRoute) {
        targetMs_.store(highLatencyRoute ? 128.0 : 80.0, std::memory_order_relaxed);
    }

private:
    void GrowTarget() {
        double t = targetMs_.load(std::memory_order_relaxed);
        t = t < 128.0 ? 128.0 : (t < 192.0 ? 192.0 : t); // grow fast on crackle
        targetMs_.store(t, std::memory_order_relaxed);
        stablePulls_ = 0;
    }
    void RelaxTarget() {
        if (++stablePulls_ < 1200) return; // ~20s stable before relaxing
        stablePulls_ = 0;
        double t = targetMs_.load(std::memory_order_relaxed);
        if (t > 80.0) targetMs_.store(t - 16.0, std::memory_order_relaxed);
    }

    double inputRate_;
    double outputRate_;
    std::size_t capacity_;
    std::vector<float> ring_;
    std::atomic<std::size_t> writePos_{0};
    std::atomic<std::size_t> readPos_{0};
    std::atomic<double> targetMs_{80.0};
    std::atomic<std::uint64_t> underruns_{0};
    std::atomic<std::uint64_t> overruns_{0};
    double phase_ = 0.0;
    int stablePulls_ = 0;
};

} // namespace mikan
