// 音效、频谱、响度测量的 C 接口实现。
// Dsp 来自鸿蒙版 cpp/dsp.h（原样复制）；频谱算法同鸿蒙版 fxplayer.cpp 的 Spectrum / Wave；
// 响度 Meter 同鸿蒙版 loudness.cpp（解码部分换成 Swift 里的 AVAudioFile）。
#include "FxBridge.h"

#include "dsp.h"

#include <atomic>
#include <cmath>
#include <mutex>
#include <vector>

namespace {

constexpr int kScope = 16384; // 频谱取样环（2 的幂）
constexpr int kFftN = 2048;

struct Fx {
    Dsp dsp;
    double rate = 44100;
    std::mutex paramMu;
    FxParams pending;
    std::atomic<bool> dirty{false};
    std::vector<float> inter; // 交错立体声临时缓冲
    std::vector<float> scope = std::vector<float>(kScope, 0.0f);
    std::atomic<int64_t> written{0};
    std::atomic<bool> clearReq{false}; // 换歌：渲染线程下一块开始前清空滤波器 / 限幅器状态
    // 诊断：自上次读取以来的峰值（处理前 / 处理后）和削波样本数
    std::atomic<float> peakIn{0}, peakOut{0};
    std::atomic<int> clips{0};
};

void Fft(std::vector<double> &r, std::vector<double> &im)
{
    int n = static_cast<int>(r.size());
    for (int a = 1, j = 0; a < n; a++) {
        int bit = n >> 1;
        for (; (j & bit) != 0; bit >>= 1) {
            j ^= bit;
        }
        j ^= bit;
        if (a < j) {
            std::swap(r[a], r[j]);
            std::swap(im[a], im[j]);
        }
    }
    for (int len = 2; len <= n; len <<= 1) {
        double ang = -2 * M_PI / len;
        double wr = std::cos(ang);
        double wi = std::sin(ang);
        for (int s = 0; s < n; s += len) {
            double cr = 1;
            double ci = 0;
            for (int k = 0; k < len / 2; k++) {
                int a = s + k;
                int b = a + len / 2;
                double tr = r[b] * cr - im[b] * ci;
                double ti = r[b] * ci + im[b] * cr;
                r[b] = r[a] - tr;
                im[b] = im[a] - ti;
                r[a] += tr;
                im[a] += ti;
                double nr = cr * wr - ci * wi;
                ci = cr * wi + ci * wr;
                cr = nr;
            }
        }
    }
}

// 「正在听到」的位置：已写出的样本数减去输出延迟
bool HeardPos(Fx *fx, int need, int delayFrames, int64_t &heard)
{
    int64_t written = fx->written.load();
    heard = written - (delayFrames > 0 ? delayFrames : 0);
    if (written - heard > kScope - need) {
        heard = written - (kScope - need);
    }
    return heard >= need;
}

// ---- 响度（同鸿蒙版 loudness.cpp）----
struct Bq {
    double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    double z1 = 0, z2 = 0;
    inline double Run(double x)
    {
        double y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }
};

void KWeight(double fs, Bq &shelf, Bq &hp)
{
    {
        double G = 3.99984385397, Q = 0.7071752369554193, fc = 1681.9744509555319;
        double A = std::pow(10, G / 40), w = 2 * M_PI * fc / fs, al = std::sin(w) / (2 * Q), c = std::cos(w);
        double sA = 2 * std::sqrt(A) * al;
        double b0 = A * ((A + 1) + (A - 1) * c + sA), b1 = -2 * A * ((A - 1) + (A + 1) * c),
               b2 = A * ((A + 1) + (A - 1) * c - sA);
        double a0 = (A + 1) - (A - 1) * c + sA, a1 = 2 * ((A - 1) - (A + 1) * c), a2 = (A + 1) - (A - 1) * c - sA;
        shelf.b0 = b0 / a0;
        shelf.b1 = b1 / a0;
        shelf.b2 = b2 / a0;
        shelf.a1 = a1 / a0;
        shelf.a2 = a2 / a0;
    }
    {
        double Q = 0.5003270373253953, fc = 38.13547087613982;
        double w = 2 * M_PI * fc / fs, al = std::sin(w) / (2 * Q), c = std::cos(w);
        double a0 = 1 + al;
        hp.b0 = (1 + c) / 2 / a0;
        hp.b1 = -(1 + c) / a0;
        hp.b2 = (1 + c) / 2 / a0;
        hp.a1 = -2 * c / a0;
        hp.a2 = (1 - al) / a0;
    }
}

class Meter {
public:
    explicit Meter(int rate)
    {
        KWeight(rate, sL_, hL_);
        KWeight(rate, sR_, hR_);
        step_ = std::max(1, rate / 10); // 100ms
    }

    void Push(double l, double r)
    {
        double a = hL_.Run(sL_.Run(l));
        double b = hR_.Run(sR_.Run(r));
        acc_ += a * a + b * b;
        if (++n_ == step_) {
            sub_.push_back(acc_ / step_);
            acc_ = 0;
            n_ = 0;
        }
    }

    double Lufs() const
    {
        std::vector<double> blocks;
        for (size_t i = 3; i < sub_.size(); i++) {
            blocks.push_back((sub_[i] + sub_[i - 1] + sub_[i - 2] + sub_[i - 3]) / 4);
        }
        auto lk = [](double ms) { return -0.691 + 10 * std::log10(std::fmax(ms, 1e-20)); };
        double sum = 0;
        int cnt = 0;
        for (double z : blocks) {
            if (lk(z) > -70) {
                sum += z;
                cnt++;
            }
        }
        if (cnt == 0) {
            return -70;
        }
        double rel = lk(sum / cnt) - 10;
        sum = 0;
        cnt = 0;
        for (double z : blocks) {
            double l = lk(z);
            if (l > -70 && l > rel) {
                sum += z;
                cnt++;
            }
        }
        return cnt == 0 ? -70 : lk(sum / cnt);
    }

private:
    Bq sL_, hL_, sR_, hR_;
    int step_;
    int n_ = 0;
    double acc_ = 0;
    std::vector<double> sub_;
};

} // namespace

extern "C" {

void *amb_fx_create(double rate)
{
    Fx *fx = new Fx();
    fx->rate = rate;
    fx->inter.resize(8192 * 2);
    fx->dsp.SetRate(rate);
    return fx;
}

void amb_fx_destroy(void *h) { delete static_cast<Fx *>(h); }

void amb_fx_reset(void *h, double rate)
{
    Fx *fx = static_cast<Fx *>(h);
    if (rate > 0 && rate != fx->rate) {
        fx->rate = rate;
        fx->dsp.SetRate(rate);
    } else {
        fx->dsp.Clear();
    }
}

void amb_fx_set_params(void *h, bool eqOn, const double *gains, double preamp, bool loudness, int crossfeed, int width,
                       double volDb, double gainDb)
{
    Fx *fx = static_cast<Fx *>(h);
    FxParams p;
    p.eqOn = eqOn;
    for (int i = 0; i < 10; i++) {
        p.gains[i] = gains != nullptr ? gains[i] : 0;
    }
    p.preamp = preamp;
    p.loudness = loudness;
    p.crossfeed = crossfeed;
    p.width = width;
    p.volDb = volDb;
    p.gainDb = gainDb;
    {
        std::lock_guard<std::mutex> lk(fx->paramMu);
        fx->pending = p;
    }
    fx->dirty = true;
}

void amb_fx_process(void *h, float *left, float *right, int frames)
{
    Fx *fx = static_cast<Fx *>(h);
    if (frames <= 0 || left == nullptr) {
        return;
    }
    if (right == nullptr) {
        right = left;
    }
    if (fx->clearReq.exchange(false)) {
        fx->dsp.Clear();
    }
    if (fx->dirty.load()) {
        std::unique_lock<std::mutex> lk(fx->paramMu, std::try_to_lock);
        if (lk.owns_lock()) {
            fx->dsp.Apply(fx->pending);
            fx->dirty = false;
        }
    }
    if (static_cast<int>(fx->inter.size()) < frames * 2) {
        fx->inter.resize(frames * 2); // 很少发生（系统一般一次只要几百帧）
    }
    float *x = fx->inter.data();
    float pin = 0;
    for (int i = 0; i < frames; i++) {
        x[2 * i] = left[i];
        x[2 * i + 1] = right[i];
        pin = std::fmax(pin, std::fmax(std::fabs(left[i]), std::fabs(right[i])));
    }
    fx->dsp.Process(x, frames);
    int64_t w0 = fx->written.load();
    float *sc = fx->scope.data();
    float pout = 0;
    int nclip = 0;
    for (int i = 0; i < frames; i++) {
        float a = std::fmax(std::fabs(x[2 * i]), std::fabs(x[2 * i + 1]));
        pout = std::fmax(pout, a);
        if (a >= 0.999f) {
            nclip++;
        }
        left[i] = x[2 * i];
        if (right != left) {
            right[i] = x[2 * i + 1];
        }
        sc[(w0 + i) & (kScope - 1)] = (x[2 * i] + x[2 * i + 1]) * 0.5f;
    }
    fx->written += frames;
    if (pin > fx->peakIn.load()) {
        fx->peakIn = pin;
    }
    if (pout > fx->peakOut.load()) {
        fx->peakOut = pout;
    }
    if (nclip > 0) {
        fx->clips += nclip;
    }
}

void amb_fx_clear(void *h) { static_cast<Fx *>(h)->clearReq = true; }

void amb_fx_diag(void *h, float *peakIn, float *peakOut, int *clips)
{
    Fx *fx = static_cast<Fx *>(h);
    *peakIn = fx->peakIn.exchange(0);
    *peakOut = fx->peakOut.exchange(0);
    *clips = fx->clips.exchange(0);
}

bool amb_fx_wave(void *h, float *dst, int n, int delayFrames)
{
    Fx *fx = static_cast<Fx *>(h);
    if (n <= 0 || n > kScope / 2) {
        return false;
    }
    int64_t heard = 0;
    if (!HeardPos(fx, n, delayFrames, heard)) {
        return false;
    }
    const float *sc = fx->scope.data();
    for (int i = 0; i < n; i++) {
        dst[i] = sc[(heard - n + i) & (kScope - 1)];
    }
    return true;
}

// 和电脑版 LightBar.Spectrum 同样的算法：2048 点汉宁窗 FFT，40 Hz~16 kHz 按对数分 n 段取最大值，
// 转 dB 并每倍频程补 3 dB
bool amb_fx_spectrum(void *h, float *bandsDb, int n, float *rmsDb, int delayFrames)
{
    Fx *fx = static_cast<Fx *>(h);
    if (n <= 0) {
        return false;
    }
    int64_t heard = 0;
    if (!HeardPos(fx, kFftN, delayFrames, heard)) {
        return false;
    }
    static std::vector<double> win;
    if (win.size() != kFftN) {
        win.resize(kFftN);
        for (int i = 0; i < kFftN; i++) {
            win[i] = 0.5 - 0.5 * std::cos(2 * M_PI * i / (kFftN - 1));
        }
    }
    std::vector<double> re(kFftN);
    std::vector<double> im(kFftN, 0.0);
    const float *sc = fx->scope.data();
    double sum = 0;
    for (int i = 0; i < kFftN; i++) {
        double x = sc[(heard - kFftN + i) & (kScope - 1)];
        sum += x * x;
        re[i] = x * win[i];
    }
    *rmsDb = static_cast<float>(10 * std::log10(sum / kFftN + 1e-12));
    Fft(re, im);
    double rate = std::max(8000.0, fx->rate);
    double binHz = rate / kFftN;
    double fmin = 40;
    double fmax = std::min(16000.0, rate / 2 * 0.95);
    for (int b = 0; b < n; b++) {
        double f0 = fmin * std::pow(fmax / fmin, static_cast<double>(b) / n);
        double f1 = fmin * std::pow(fmax / fmin, static_cast<double>(b + 1) / n);
        int i0 = static_cast<int>(std::floor(f0 / binHz));
        int i1 = std::max(i0, static_cast<int>(std::ceil(f1 / binHz)) - 1);
        double m = 0;
        for (int i = std::max(1, i0); i <= std::min(kFftN / 2 - 1, i1); i++) {
            m = std::max(m, std::sqrt(re[i] * re[i] + im[i] * im[i]) / (kFftN / 4.0));
        }
        double fc = std::sqrt(f0 * f1);
        bandsDb[b] = static_cast<float>(20 * std::log10(m + 1e-9) + 3 * std::log2(fc / 1000));
    }
    return true;
}

void *amb_lm_create(int rate) { return new Meter(rate > 0 ? rate : 44100); }

void amb_lm_push(void *m, const float *left, const float *right, int frames)
{
    Meter *mt = static_cast<Meter *>(m);
    if (right == nullptr || right == left) {
        // 单声道按 BS.1770 只算一个声道：两边各一半能量
        for (int i = 0; i < frames; i++) {
            double v = left[i] * M_SQRT1_2;
            mt->Push(v, v);
        }
        return;
    }
    for (int i = 0; i < frames; i++) {
        mt->Push(left[i], right[i]);
    }
}

double amb_lm_lufs(void *m) { return static_cast<Meter *>(m)->Lufs(); }

void amb_lm_destroy(void *m) { delete static_cast<Meter *>(m); }

} // extern "C"
