#include "../Bridge/MKAudioDRC.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>

int main() {
    using mikan::AudioDRC;
    AudioDRC drc(32728.0, 48000.0, 32728); // 1s ring

    // Push 200ms of a sine, pull 10ms chunks; output must be non-silent
    // and no underrun should occur while data remains.
    std::vector<float> in(6546 * 2);
    for (std::size_t i = 0; i < 6546; ++i) {
        in[i * 2] = in[i * 2 + 1] = std::sin(i * 0.05f) * 0.5f;
    }
    assert(drc.Push(in.data(), 6546) == 6546);
    std::vector<float> out(480 * 2, 0.0f);
    double energy = 0;
    for (int chunk = 0; chunk < 10; ++chunk) {
        drc.Pull(out.data(), 480);
        for (float v : out) energy += std::abs(v);
    }
    assert(energy > 1.0);
    assert(drc.Underruns() == 0);

    // Drain completely, then pull: underrun counted, target buffer grows.
    std::vector<float> big(48000 * 2, 0.0f);
    for (int i = 0; i < 4; ++i) drc.Pull(big.data(), 48000);
    assert(drc.Underruns() > 0);
    assert(drc.TargetBufferMs() >= 96.0);

    // Route hint raises the starting target.
    AudioDRC drc2(32728.0, 48000.0, 32728);
    drc2.SetRouteLatencyHint(true);
    assert(drc2.TargetBufferMs() == 112.0);

    std::printf("audio DRC tests passed (underruns=%llu target=%.0fms)\n",
                (unsigned long long)drc.Underruns(), drc.TargetBufferMs());
    return 0;
}
