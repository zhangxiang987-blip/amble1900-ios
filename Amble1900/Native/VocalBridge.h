// 人声能量曲线（对应鸿蒙版 cpp/vocal.cpp 的 Analyzer）：解码在 Swift 侧用 AVAudioFile，
// 这里只做分帧 + FFT：每 10ms 一帧，按左右声道相似度只留居中的声音，累加 200–4000Hz 能量。
#ifndef AMB_VOCAL_BRIDGE_H
#define AMB_VOCAL_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

void *amb_vocal_create(int sampleRate);
void amb_vocal_push(void *h, const float *left, const float *right, int frames);
/// 每帧间隔（毫秒）
double amb_vocal_hop_ms(void *h);
/// 已算出的帧数
int amb_vocal_count(void *h);
/// 把能量曲线复制到 dst（最多 n 个）
void amb_vocal_copy(void *h, float *dst, int n);
void amb_vocal_destroy(void *h);

#ifdef __cplusplus
}
#endif

#endif
