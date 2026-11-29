// Swift 调用的 C 接口：音效处理链（dsp.h）、频谱 / 波形取样、响度测量（loudness 的 Meter）。
// 实现在 FxBridge.cpp，C++ 代码和鸿蒙版 entry/src/main/cpp 保持一致。
#ifndef AMB_FX_BRIDGE_H
#define AMB_FX_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---- 音效 ----
void *amb_fx_create(double rate);
void amb_fx_destroy(void *h);
/// 换采样率并清空滤波器状态（只在引擎停着时调用）
void amb_fx_reset(void *h, double rate);
/// 设新参数（主线程）；渲染线程在下一块开始时取用。gains 指向 10 个 double
void amb_fx_set_params(void *h, bool eqOn, const double *gains, double preamp, bool loudness, int crossfeed, int width,
                       double volDb, double gainDb);
/// 渲染线程：两个声道就地处理，同时把结果写进频谱取样环
void amb_fx_process(void *h, float *left, float *right, int frames);
/// 换歌时调用（任意线程）：渲染线程在下一块开始前清空 EQ / 响度补偿 / 交叉馈送 / 限幅器状态，
/// 均衡增益也不再从上一首渐变过来，第一块就用新歌的值
void amb_fx_clear(void *h);
/// 诊断：取出并清零自上次调用以来的峰值（处理前 / 处理后，线性）和削波样本数（|x| ≥ 0.999）
void amb_fx_diag(void *h, float *peakIn, float *peakOut, int *clips);

// ---- 频谱 / 波形 ----
/// 取「delayFrames 帧之前」写出的 2048 个样本做 FFT，40 Hz~16 kHz 按对数分 n 段（dB），rmsDb 是整体音量。没数据返回 false
bool amb_fx_spectrum(void *h, float *bandsDb, int n, float *rmsDb, int delayFrames);
/// 波形：同样位置往前 n 个单声道样本
bool amb_fx_wave(void *h, float *dst, int n, int delayFrames);

// ---- 响度测量（EBU R128 积分响度）----
void *amb_lm_create(int rate);
void amb_lm_push(void *m, const float *left, const float *right, int frames);
double amb_lm_lufs(void *m);
void amb_lm_destroy(void *m);

#ifdef __cplusplus
}
#endif

#endif
