// 系统解不了的格式（APE、WMA、WavPack、TTA、OGG / Opus、Musepack）用自带的 FFmpeg 解码。
// 实现在 DecoderBridge.c；FFmpeg 只开了这几种解码器，在云端编译时现编（见 scripts/build-ffmpeg.sh）。
#ifndef AMB_DECODER_BRIDGE_H
#define AMB_DECODER_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 打开失败返回 NULL
void *amb_dec_open(const char *path);
void amb_dec_close(void *h);

int amb_dec_sample_rate(void *h);
/// 原始位深（16 / 24 / 32），不知道时返回 0
int amb_dec_bits(void *h);
/// 无损编码（APE、WavPack、TTA、WMA Lossless）
bool amb_dec_lossless(void *h);
double amb_dec_duration_ms(void *h);

/// 解码下一段，输出立体声 float（左右分开）。返回帧数；0 = 结束；-1 = 出错
int amb_dec_read(void *h, float *left, float *right, int maxFrames);

/// 读标签（title / artist / album / album_artist / lyrics），没有时返回 false
bool amb_dec_tag(void *h, const char *key, char *buf, int bufLen);
/// 内嵌封面图片的原始数据（JPEG / PNG），没有时返回 0；数据在 amb_dec_close 前有效
int amb_dec_cover(void *h, const uint8_t **data);

#ifdef __cplusplus
}
#endif

#endif
