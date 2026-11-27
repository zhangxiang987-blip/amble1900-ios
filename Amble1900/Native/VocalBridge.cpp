// 和鸿蒙版 entry/src/main/cpp/vocal.cpp 的 Fft / Analyzer 一致（去掉了系统解码部分）
#include "VocalBridge.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

namespace {

// 原地基 2 FFT
class Fft {
public:
    explicit Fft(int n) : n_(n), rev_(n), cos_(n / 2), sin_(n / 2)
    {
        int bits = 0;
        while ((1 << bits) < n) {
            bits++;
        }
        for (int i = 0; i < n; i++) {
            int r = 0;
            for (int b = 0; b < bits; b++) {
                if (i & (1 << b)) {
                    r |= 1 << (bits - 1 - b);
                }
            }
            rev_[i] = r;
        }
        for (int i = 0; i < n / 2; i++) {
            cos_[i] = static_cast<float>(std::cos(-2.0 * M_PI * i / n));
            sin_[i] = static_cast<float>(std::sin(-2.0 * M_PI * i / n));
        }
    }

    void Run(float *re, float *im) const
    {
        for (int i = 0; i < n_; i++) {
            int j = rev_[i];
            if (i < j) {
                std::swap(re[i], re[j]);
                std::swap(im[i], im[j]);
            }
        }
        for (int len = 2; len <= n_; len <<= 1) {
            int half = len / 2;
            int step = n_ / len;
            for (int i = 0; i < n_; i += len) {
                for (int k = 0; k < half; k++) {
                    float wr = cos_[k * step];
                    float wi = sin_[k * step];
                    int a = i + k;
                    int b = a + half;
                    float vr = re[b] * wr - im[b] * wi;
                    float vi = re[b] * wi + im[b] * wr;
                    re[b] = re[a] - vr;
                    im[b] = im[a] - vi;
                    re[a] += vr;
                    im[a] += vi;
                }
            }
        }
    }

private:
    int n_;
    std::vector<int> rev_;
    std::vector<float> cos_;
    std::vector<float> sin_;
};

// 流式分帧：样本陆续进来，攒够一帧就算一帧
class Analyzer {
public:
    explicit Analyzer(int sampleRate)
        : sr_(sampleRate),
          n_(sampleRate >= 30000 ? 2048 : 1024),
          hop_(static_cast<int>(std::lround(sampleRate / 100.0))),
          fft_(n_),
          win_(n_),
          lr_(n_), li_(n_), rr_(n_), ri_(n_)
    {
        for (int i = 0; i < n_; i++) {
            win_[i] = static_cast<float>(0.5 - 0.5 * std::cos(2.0 * M_PI * i / (n_ - 1)));
        }
        double binHz = static_cast<double>(sr_) / n_;
        k0_ = static_cast<int>(std::lround(200.0 / binHz));
        k1_ = static_cast<int>(std::lround(4000.0 / binHz));
    }

    void Push(float l, float r)
    {
        bufL_.push_back(l);
        bufR_.push_back(r);
        if (static_cast<int>(bufL_.size()) - head_ >= n_) {
            Frame();
            head_ += hop_;
            if (head_ > 1 << 16) {
                bufL_.erase(bufL_.begin(), bufL_.begin() + head_);
                bufR_.erase(bufR_.begin(), bufR_.begin() + head_);
                head_ = 0;
            }
        }
    }

    double HopMs() const { return hop_ * 1000.0 / sr_; }
    std::vector<float> &Energy() { return energy_; }

private:
    void Frame()
    {
        const float *L = bufL_.data() + head_;
        const float *R = bufR_.data() + head_;
        for (int i = 0; i < n_; i++) {
            lr_[i] = L[i] * win_[i];
            li_[i] = 0;
            rr_[i] = R[i] * win_[i];
            ri_[i] = 0;
        }
        fft_.Run(lr_.data(), li_.data());
        fft_.Run(rr_.data(), ri_.data());
        double e = 0;
        for (int k = k0_; k <= k1_; k++) {
            float pl = lr_[k] * lr_[k] + li_[k] * li_[k];
            float pr = rr_[k] * rr_[k] + ri_[k] * ri_[k];
            float sum = pl + pr;
            if (sum < 1e-12f) {
                continue;
            }
            float sim = 2 * (lr_[k] * rr_[k] + li_[k] * ri_[k]) / sum;
            if (sim <= 0) {
                continue;
            }
            float s2 = sim * sim;
            float s4 = s2 * s2;
            float s8 = s4 * s4;
            float mr = (lr_[k] + rr_[k]) * 0.5f;
            float mi = (li_[k] + ri_[k]) * 0.5f;
            e += (mr * mr + mi * mi) * s8 * s8;
        }
        energy_.push_back(static_cast<float>(e));
    }

    int sr_;
    int n_;
    int hop_;
    int k0_ = 0;
    int k1_ = 0;
    Fft fft_;
    std::vector<float> win_;
    std::vector<float> lr_, li_, rr_, ri_;
    std::vector<float> bufL_, bufR_;
    int head_ = 0;
    std::vector<float> energy_;
};

} // namespace

extern "C" {

void *amb_vocal_create(int sampleRate)
{
    return new Analyzer(sampleRate > 0 ? sampleRate : 44100);
}

void amb_vocal_push(void *h, const float *left, const float *right, int frames)
{
    auto *a = static_cast<Analyzer *>(h);
    for (int i = 0; i < frames; i++) {
        a->Push(left[i], right[i]);
    }
}

double amb_vocal_hop_ms(void *h)
{
    return static_cast<Analyzer *>(h)->HopMs();
}

int amb_vocal_count(void *h)
{
    return static_cast<int>(static_cast<Analyzer *>(h)->Energy().size());
}

void amb_vocal_copy(void *h, float *dst, int n)
{
    auto &e = static_cast<Analyzer *>(h)->Energy();
    int m = std::min(n, static_cast<int>(e.size()));
    if (m > 0) {
        std::memcpy(dst, e.data(), sizeof(float) * m);
    }
}

void amb_vocal_destroy(void *h)
{
    delete static_cast<Analyzer *>(h);
}

} // extern "C"
