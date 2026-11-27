// 音效处理链（移植自电脑版 amble1900 的 Dsp.cs）：
//   自动余量 → 10 段均衡器 → 响度补偿 → 立体声宽度 → 耳机交叉馈送 → 预读限幅器
// 限幅器只在真正要超过满幅时才压，平时原样通过；自动余量只在提升会导致过载时才降音量。
#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

struct FxParams {
    bool eqOn = false;
    double gains[10] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
    double preamp = 0;
    bool loudness = false;
    int crossfeed = 0; // 0 关 1 轻 2 中 3 强
    int width = 1;     // 0 窄 1 标准 2 宽 3 更宽
    double volDb = 0;  // 系统媒体音量比满音量低多少 dB（≤0），响度补偿据此计算
    double gainDb = 0; // 音量均衡给这首加的增益（-15 ~ +10 dB），在限幅器之前生效
};

// 双二阶滤波器（RBJ 公式，转置直接 II 型），两个声道各自的状态
class Biquad {
public:
    double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;

    bool Flat() const { return b0 == 1 && b1 == 0 && b2 == 0 && a1 == 0 && a2 == 0; }
    void Clear() { l1 = l2 = r1 = r2 = 0; }
    void SetFlat()
    {
        b0 = 1;
        b1 = b2 = a1 = a2 = 0;
    }

    inline void Run(double &l, double &r)
    {
        double y = b0 * l + l1;
        l1 = b1 * l - a1 * y + l2;
        l2 = b2 * l - a2 * y;
        l = y;
        y = b0 * r + r1;
        r1 = b1 * r - a1 * y + r2;
        r2 = b2 * r - a2 * y;
        r = y;
    }

    void Peak(double f, double db, double q, double fs)
    {
        if (db == 0) {
            SetFlat();
            return;
        }
        double A = std::pow(10, db / 40);
        double w = 2 * M_PI * std::fmin(f, fs * 0.45) / fs;
        double al = std::sin(w) / (2 * q);
        double c = std::cos(w);
        Set(1 + al * A, -2 * c, 1 - al * A, 1 + al / A, -2 * c, 1 - al / A);
    }

    // 搁架滤波器，坡度 S = 1
    void Shelf(bool low, double f, double db, double fs)
    {
        if (db == 0) {
            SetFlat();
            return;
        }
        double A = std::pow(10, db / 40);
        double w = 2 * M_PI * std::fmin(f, fs * 0.45) / fs;
        double c = std::cos(w);
        double al = std::sin(w) / 2 * std::sqrt(2.0);
        double sa = 2 * std::sqrt(A) * al;
        if (low) {
            Set(A * ((A + 1) - (A - 1) * c + sa), 2 * A * ((A - 1) - (A + 1) * c), A * ((A + 1) - (A - 1) * c - sa),
                (A + 1) + (A - 1) * c + sa, -2 * ((A - 1) + (A + 1) * c), (A + 1) + (A - 1) * c - sa);
        } else {
            Set(A * ((A + 1) + (A - 1) * c + sa), -2 * A * ((A - 1) + (A + 1) * c), A * ((A + 1) + (A - 1) * c - sa),
                (A + 1) - (A - 1) * c + sa, 2 * ((A - 1) - (A + 1) * c), (A + 1) - (A - 1) * c - sa);
        }
    }

    // 频率 f 处的增益（dB）
    double MagDb(double f, double fs) const
    {
        if (Flat()) {
            return 0;
        }
        double w = 2 * M_PI * f / fs;
        double c1 = std::cos(w), s1 = std::sin(w), c2 = std::cos(2 * w), s2 = std::sin(2 * w);
        double nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2);
        double dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2);
        return 10 * std::log10((nr * nr + ni * ni) / std::fmax(1e-30, dr * dr + di * di));
    }

private:
    double l1 = 0, l2 = 0, r1 = 0, r2 = 0;

    void Set(double B0, double B1, double B2, double A0, double A1, double A2)
    {
        b0 = B0 / A0;
        b1 = B1 / A0;
        b2 = B2 / A0;
        a1 = A1 / A0;
        a2 = A2 / A0;
    }
};

// 耳机交叉馈送（bs2b 式：对侧低通 + 本侧高频补偿）
class Crossfeed {
public:
    void Clear() { loL = loR = hiL = hiR = inL = inR = 0; }

    void Set(double fcut, double feedDb, double fs)
    {
        double gbLo = feedDb * -5 / 6 - 3, gbHi = feedDb / 6 - 3;
        double gLo = std::pow(10, gbLo / 20), gHi = 1 - std::pow(10, gbHi / 20);
        double fcHi = fcut * std::pow(2, (gbLo - 20 * std::log10(gHi)) / 12);
        double x = std::exp(-2 * M_PI * fcut / fs);
        b1lo = x;
        a0lo = gLo * (1 - x);
        x = std::exp(-2 * M_PI * fcHi / fs);
        b1hi = x;
        a0hi = 1 - gHi * (1 - x);
        a1hi = -x;
        gain = 1 / (1 - gHi + gLo);
    }

    inline void Run(double &l, double &r)
    {
        loL = a0lo * l + b1lo * loL;
        loR = a0lo * r + b1lo * loR;
        hiL = a0hi * l + a1hi * inL + b1hi * hiL;
        hiR = a0hi * r + a1hi * inR + b1hi * hiR;
        inL = l;
        inR = r;
        l = (hiL + loR) * gain;
        r = (hiR + loL) * gain;
    }

private:
    double a0lo = 0, b1lo = 0, a0hi = 1, a1hi = 0, b1hi = 0, gain = 1;
    double loL = 0, loR = 0, hiL = 0, hiR = 0, inL = 0, inR = 0;
};

// 预读限幅器：2 ms 预读，立体声联动，-0.3 dBFS 上限。信号不超过上限时输出就是延迟 2 ms 的原样信号。
class Limiter {
public:
    static constexpr double kCeil = 0.966;

    explicit Limiter(double fs = 44100) { Init(fs); }

    void Init(double fs)
    {
        L = std::max(16, static_cast<int>(fs * 0.002));
        rc = 1 - std::exp(-1 / (fs * 0.08));
        dl.assign(L - 1, 0);
        dr.assign(L - 1, 0);
        cap = L + 2;
        qv.assign(cap, 1);
        qi.assign(cap, 0);
        box.assign(L, 1);
        Clear();
    }

    void Clear()
    {
        std::fill(dl.begin(), dl.end(), 0);
        std::fill(dr.begin(), dr.end(), 0);
        dpos = 0;
        qh = qt = 0;
        n = 0;
        rel = 1;
        std::fill(box.begin(), box.end(), 1);
        boxSum = L;
        bpos = 0;
    }

    inline void Run(double &l, double &r)
    {
        double pk = std::fmax(std::fabs(l), std::fabs(r));
        double g = pk > kCeil ? kCeil / pk : 1;
        while (qt > qh && qv[(qt - 1) % cap] >= g) {
            qt--;
        }
        qv[qt % cap] = g;
        qi[qt % cap] = n;
        qt++;
        while (qi[qh % cap] <= n - L) {
            qh++;
        }
        double m = qv[qh % cap];
        rel = m < rel ? m : rel + (m - rel) * rc;
        boxSum += rel - box[bpos];
        box[bpos] = rel;
        if (++bpos == L) {
            bpos = 0;
        }
        if ((n & 0xFFFF) == 0) { // 防累计误差
            double s = 0;
            for (int i = 0; i < L; i++) {
                s += box[i];
            }
            boxSum = s;
        }
        double gs = boxSum / L;
        if (gs > 1) {
            gs = 1;
        }
        n++;
        double ol = dl[dpos], orr = dr[dpos];
        dl[dpos] = l;
        dr[dpos] = r;
        if (++dpos == static_cast<int>(dl.size())) {
            dpos = 0;
        }
        ol *= gs;
        orr *= gs;
        l = ol > 1 ? 1 : (ol < -1 ? -1 : ol);
        r = orr > 1 ? 1 : (orr < -1 ? -1 : orr);
    }

private:
    int L = 16;
    double rc = 0;
    std::vector<double> dl, dr;
    int dpos = 0;
    std::vector<double> qv;
    std::vector<int64_t> qi;
    int64_t qh = 0, qt = 0;
    int cap = 18;
    std::vector<double> box;
    double boxSum = 0;
    int bpos = 0;
    double rel = 1;
    int64_t n = 0;
};

class Dsp {
public:
    void SetRate(double rate)
    {
        fs = rate;
        lim.Init(rate);
        Apply(params, true);
        Clear();
    }

    void Clear()
    {
        for (auto &b : bands) {
            b.Clear();
        }
        loudLo.Clear();
        loudHi.Clear();
        cf.Clear();
        lim.Clear();
        gainLin = -1;
    }

    // 应用新参数（只重算变了的部分）
    void Apply(const FxParams &p, bool force = false)
    {
        bool eqChanged = force || p.eqOn != params.eqOn || p.preamp != params.preamp;
        for (int i = 0; i < 10; i++) {
            if (force || p.gains[i] != params.gains[i]) {
                bands[i].Peak(kFreqs[i], p.gains[i], 1.41, fs);
                eqChanged = true;
            }
        }
        if (eqChanged && p.eqOn && !params.eqOn) {
            for (auto &b : bands) {
                b.Clear();
            }
        }
        double lb = 0, lt = 0;
        if (p.loudness) {
            LoudnessCurve(p.volDb, lb, lt);
        }
        bool loudChanged = force || lb != loudBass || lt != loudTreb;
        if (loudChanged) {
            loudBass = lb;
            loudTreb = lt;
            loudLo.Shelf(true, 110, lb, fs);
            loudHi.Shelf(false, 9000, lt, fs);
        }
        if (force || p.crossfeed != params.crossfeed) {
            // 数值是对侧比本侧低多少 dB，越小馈送越强
            if (p.crossfeed == 1) {
                cf.Set(650, 9.5, fs);
            } else if (p.crossfeed == 2) {
                cf.Set(700, 6, fs);
            } else if (p.crossfeed == 3) {
                cf.Set(700, 4.5, fs);
            }
            cf.Clear();
        }
        params = p;
        if (eqChanged || loudChanged) {
            // 整条曲线的最高点；手机的系统音量在本链路之后才生效，所以按满音量算余量
            double mx = -100;
            for (int i = 0; i <= 120; i++) {
                double f = 20 * std::pow(1000, i / 120.0);
                if (f > fs * 0.45) {
                    break;
                }
                double s = loudLo.MagDb(f, fs) + loudHi.MagDb(f, fs);
                if (p.eqOn) {
                    s += p.preamp;
                    for (int b = 0; b < 10; b++) {
                        if (p.gains[b] != 0) {
                            s += bands[b].MagDb(f, fs);
                        }
                    }
                }
                mx = std::fmax(mx, s);
            }
            maxRespDb = mx;
        }
    }

    // 交错立体声 float，就地处理
    void Process(float *x, int frames)
    {
        if (frames <= 0) {
            return;
        }
        const FxParams &p = params;
        bool eqOn = p.eqOn;
        double pre = eqOn ? std::pow(10, p.preamp / 20) : 1;
        bool useLoud = !loudLo.Flat() || !loudHi.Flat();
        bool useCf = p.crossfeed > 0;
        static const double kWidth[4] = {0.7, 1.0, 1.3, 1.6};
        double w = kWidth[p.width < 0 ? 0 : (p.width > 3 ? 3 : p.width)];
        bool useW = w != 1;
        double headTarget = maxRespDb > 0 ? std::pow(10, -maxRespDb / 20) : 1;
        double h0 = head, h1 = headTarget;
        head = headTarget;
        double g1 = std::pow(10, p.gainDb / 20), g0 = gainLin < 0 ? g1 : gainLin;
        gainLin = g1;
        for (int f = 0; f < frames; f++) {
            double t = frames > 1 ? static_cast<double>(f) / (frames - 1) : 1;
            double hg = h0 != h1 ? h0 + (h1 - h0) * t : h1;
            double l = x[2 * f] * pre * hg, r = x[2 * f + 1] * pre * hg;
            if (eqOn) {
                for (int b = 0; b < 10; b++) {
                    if (p.gains[b] != 0) {
                        bands[b].Run(l, r);
                    }
                }
            }
            if (useLoud) {
                loudLo.Run(l, r);
                loudHi.Run(l, r);
            }
            if (useW) {
                double m = (l + r) * 0.5, s = (l - r) * 0.5 * w;
                l = m + s;
                r = m - s;
            }
            if (useCf) {
                cf.Run(l, r);
            }
            double gg = g0 != g1 ? g0 + (g1 - g0) * t : g1;
            l *= gg;
            r *= gg;
            lim.Run(l, r);
            x[2 * f] = static_cast<float>(l);
            x[2 * f + 1] = static_cast<float>(r);
        }
    }

    // 当前音量下响度补偿的低音 / 高音提升（dB）。volDb ≤ 0
    static void LoudnessCurve(double volDb, double &bassDb, double &trebDb)
    {
        double att = -volDb;
        bassDb = std::fmax(0, std::fmin(10, (att - 3) * 0.4));
        trebDb = std::fmax(0, std::fmin(4, (att - 3) * 0.13));
        bassDb = std::round(bassDb * 4) / 4;
        trebDb = std::round(trebDb * 4) / 4;
    }

private:
    static constexpr double kFreqs[10] = {31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000};
    double fs = 44100;
    FxParams params;
    Biquad bands[10];
    Biquad loudLo, loudHi;
    double loudBass = -1, loudTreb = -1;
    Crossfeed cf;
    Limiter lim;
    double maxRespDb = 0;
    double head = 1;
    double gainLin = -1; // 上一块用的均衡增益（线性），换歌后第一块直接用新值
};
