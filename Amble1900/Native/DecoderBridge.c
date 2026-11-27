// 用 FFmpeg（libavformat + libavcodec + libswresample）解码，统一转成 float 立体声
#include "DecoderBridge.h"

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/channel_layout.h>
#include <libavutil/dict.h>
#include <libswresample/swresample.h>

#include <stdlib.h>
#include <string.h>

typedef struct {
    AVFormatContext *fmt;
    AVCodecContext *dec;
    SwrContext *swr;
    AVPacket *pkt;
    AVFrame *frm;
    int stream;
    int rate;
    float *pend; // 已解码、还没交出去的样本（左右交错）
    int pendFrames;
    int pendPos;
    int pendCap;
    int eof;     // 文件读完了（已经给解码器发了结束信号）
} AmbDec;

void amb_dec_close(void *h)
{
    AmbDec *d = (AmbDec *)h;
    if (d == NULL) {
        return;
    }
    if (d->frm) {
        av_frame_free(&d->frm);
    }
    if (d->pkt) {
        av_packet_free(&d->pkt);
    }
    if (d->swr) {
        swr_free(&d->swr);
    }
    if (d->dec) {
        avcodec_free_context(&d->dec);
    }
    if (d->fmt) {
        avformat_close_input(&d->fmt);
    }
    free(d->pend);
    free(d);
}

void *amb_dec_open(const char *path)
{
    AmbDec *d = (AmbDec *)calloc(1, sizeof(AmbDec));
    if (d == NULL) {
        return NULL;
    }
    const AVCodec *codec = NULL;
    AVChannelLayout in;
    AVChannelLayout out = AV_CHANNEL_LAYOUT_STEREO;
    memset(&in, 0, sizeof(in));

    if (avformat_open_input(&d->fmt, path, NULL, NULL) < 0) {
        goto fail;
    }
    if (avformat_find_stream_info(d->fmt, NULL) < 0) {
        goto fail;
    }
    d->stream = av_find_best_stream(d->fmt, AVMEDIA_TYPE_AUDIO, -1, -1, &codec, 0);
    if (d->stream < 0 || codec == NULL) {
        goto fail;
    }
    d->dec = avcodec_alloc_context3(codec);
    if (d->dec == NULL || avcodec_parameters_to_context(d->dec, d->fmt->streams[d->stream]->codecpar) < 0) {
        goto fail;
    }
    if (avcodec_open2(d->dec, codec, NULL) < 0) {
        goto fail;
    }
    d->rate = d->dec->sample_rate > 0 ? d->dec->sample_rate : 44100;

    if (d->dec->ch_layout.nb_channels > 0 && d->dec->ch_layout.order != AV_CHANNEL_ORDER_UNSPEC) {
        av_channel_layout_copy(&in, &d->dec->ch_layout);
    } else {
        av_channel_layout_default(&in, d->dec->ch_layout.nb_channels > 0 ? d->dec->ch_layout.nb_channels : 2);
    }
    int r = swr_alloc_set_opts2(&d->swr, &out, AV_SAMPLE_FMT_FLT, d->rate, &in, d->dec->sample_fmt, d->rate, 0, NULL);
    av_channel_layout_uninit(&in);
    if (r < 0 || swr_init(d->swr) < 0) {
        goto fail;
    }
    d->pkt = av_packet_alloc();
    d->frm = av_frame_alloc();
    if (d->pkt == NULL || d->frm == NULL) {
        goto fail;
    }
    return d;

fail:
    amb_dec_close(d);
    return NULL;
}

int amb_dec_sample_rate(void *h)
{
    return ((AmbDec *)h)->rate;
}

int amb_dec_bits(void *h)
{
    AmbDec *d = (AmbDec *)h;
    int b = d->dec->bits_per_raw_sample;
    if (b <= 0) {
        b = d->fmt->streams[d->stream]->codecpar->bits_per_raw_sample;
    }
    return b > 0 ? b : 0;
}

bool amb_dec_lossless(void *h)
{
    enum AVCodecID id = ((AmbDec *)h)->dec->codec_id;
    return id == AV_CODEC_ID_APE || id == AV_CODEC_ID_WAVPACK || id == AV_CODEC_ID_TTA ||
           id == AV_CODEC_ID_WMALOSSLESS;
}

double amb_dec_duration_ms(void *h)
{
    AmbDec *d = (AmbDec *)h;
    AVStream *st = d->fmt->streams[d->stream];
    if (st->duration > 0 && st->time_base.den > 0) {
        return (double)st->duration * st->time_base.num / st->time_base.den * 1000.0;
    }
    if (d->fmt->duration > 0) {
        return (double)d->fmt->duration / AV_TIME_BASE * 1000.0;
    }
    return 0;
}

// 再解一帧放进 pend。返回 1 = 有数据，0 = 结束，-1 = 出错
static int fill(AmbDec *d)
{
    for (;;) {
        int r = avcodec_receive_frame(d->dec, d->frm);
        if (r == 0) {
            int cap = swr_get_out_samples(d->swr, d->frm->nb_samples);
            if (cap > d->pendCap) {
                float *p = (float *)realloc(d->pend, sizeof(float) * 2 * (size_t)cap);
                if (p == NULL) {
                    av_frame_unref(d->frm);
                    return -1;
                }
                d->pend = p;
                d->pendCap = cap;
            }
            uint8_t *o[1] = {(uint8_t *)d->pend};
            int got = swr_convert(d->swr, o, cap, (const uint8_t **)d->frm->extended_data, d->frm->nb_samples);
            av_frame_unref(d->frm);
            if (got < 0) {
                return -1;
            }
            d->pendFrames = got;
            d->pendPos = 0;
            if (got > 0) {
                return 1;
            }
            continue;
        }
        if (r == AVERROR_EOF) {
            return 0;
        }
        if (r != AVERROR(EAGAIN)) {
            return -1;
        }
        if (d->eof) {
            return 0;
        }
        r = av_read_frame(d->fmt, d->pkt);
        if (r < 0) {
            d->eof = 1;
            avcodec_send_packet(d->dec, NULL); // 让解码器把剩下的吐出来
            continue;
        }
        if (d->pkt->stream_index == d->stream) {
            int s = avcodec_send_packet(d->dec, d->pkt);
            av_packet_unref(d->pkt);
            // 坏掉的包跳过，不中断整首
            if (s < 0 && s != AVERROR(EAGAIN) && s != AVERROR_INVALIDDATA) {
                return -1;
            }
        } else {
            av_packet_unref(d->pkt);
        }
    }
}

int amb_dec_read(void *h, float *left, float *right, int maxFrames)
{
    AmbDec *d = (AmbDec *)h;
    int n = 0;
    while (n < maxFrames) {
        if (d->pendPos >= d->pendFrames) {
            int r = fill(d);
            if (r < 0) {
                return n > 0 ? n : -1;
            }
            if (r == 0) {
                break;
            }
        }
        int take = d->pendFrames - d->pendPos;
        if (take > maxFrames - n) {
            take = maxFrames - n;
        }
        const float *p = d->pend + 2 * d->pendPos;
        for (int i = 0; i < take; i++) {
            left[n + i] = p[2 * i];
            right[n + i] = p[2 * i + 1];
        }
        d->pendPos += take;
        n += take;
    }
    return n;
}

bool amb_dec_tag(void *h, const char *key, char *buf, int bufLen)
{
    AmbDec *d = (AmbDec *)h;
    const AVDictionaryEntry *e = av_dict_get(d->fmt->metadata, key, NULL, 0);
    if (e == NULL) {
        e = av_dict_get(d->fmt->streams[d->stream]->metadata, key, NULL, 0);
    }
    if (e == NULL || e->value == NULL || e->value[0] == 0 || bufLen <= 0) {
        return false;
    }
    strncpy(buf, e->value, (size_t)bufLen - 1);
    buf[bufLen - 1] = 0;
    return true;
}

int amb_dec_cover(void *h, const uint8_t **data)
{
    AmbDec *d = (AmbDec *)h;
    for (unsigned i = 0; i < d->fmt->nb_streams; i++) {
        AVStream *st = d->fmt->streams[i];
        if ((st->disposition & AV_DISPOSITION_ATTACHED_PIC) && st->attached_pic.size > 0) {
            *data = st->attached_pic.data;
            return st->attached_pic.size;
        }
    }
    return 0;
}
