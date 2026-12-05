#import <Foundation/Foundation.h>
#import <libavformat/avformat.h>
#import <libavcodec/avcodec.h>
#import <libswscale/swscale.h>
#import <libavutil/imgutils.h>

static double frameBrightness(AVFrame *rgbFrame) {
  const uint8_t *data = rgbFrame->data[0];
  const int linesize = rgbFrame->linesize[0];
  long long sum = 0;
  int count = 0;
  for (int y = 0; y < rgbFrame->height; y += 4) {
    const uint8_t *row = data + (size_t)y * linesize;
    for (int x = 0; x < rgbFrame->width; x += 4) {
      const uint8_t *pixel = row + (size_t)x * 4;
      sum += pixel[0] + pixel[1] + pixel[2];
      count += 3;
    }
  }
  return count ? (double)sum / count : 0;
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    if (argc < 2) { printf("usage: thumbtest file\n"); return 1; }
    NSString *path = [NSString stringWithUTF8String:argv[1]];
    printf("== %s\n", path.lastPathComponent.UTF8String);

    AVFormatContext *fmt = NULL;
    if (avformat_open_input(&fmt, path.fileSystemRepresentation, NULL, NULL) < 0) {
      printf("  open failed\n"); return 1;
    }
    avformat_find_stream_info(fmt, NULL);

    int vs = -1;
    for (int i = 0; i < (int)fmt->nb_streams; i++) {
      AVStream *s = fmt->streams[i];
      if (s->codecpar->codec_type != AVMEDIA_TYPE_VIDEO) continue;
      if (s->disposition & AV_DISPOSITION_ATTACHED_PIC) continue;
      if (s->disposition & AV_DISPOSITION_TIMED_THUMBNAILS) continue;
      vs = i; break;
    }
    if (vs < 0) { printf("  no video stream\n"); return 1; }

    AVStream *vst = fmt->streams[vs];
    const AVCodec *codec = avcodec_find_decoder(vst->codecpar->codec_id);
    AVCodecContext *cc = avcodec_alloc_context3(codec);
    avcodec_parameters_to_context(cc, vst->codecpar);
    cc->time_base = vst->time_base;
    if (codec->capabilities & AV_CODEC_CAP_OTHER_THREADS) cc->thread_count = 0;
    avcodec_open2(cc, codec, NULL);

    double dur = fmt->duration > 0 ? (double)fmt->duration / AV_TIME_BASE : 0;
    double seekSec = dur > 0 ? MAX(dur * 0.1, 5.0) : 0;
    if (argc >= 3) {
      double pct = atof(argv[2]);
      seekSec = dur * pct;
    }
    int64_t startTime = vst->start_time == AV_NOPTS_VALUE ? 0 : vst->start_time;
    int64_t target = startTime;
    if (vst->time_base.num > 0) target += (int64_t)(seekSec * vst->time_base.den / vst->time_base.num);
    printf("  duration=%.1fs seek=%.2fs\n", dur, seekSec);
    if (av_seek_frame(fmt, vs, target, AVSEEK_FLAG_BACKWARD) >= 0) avcodec_flush_buffers(cc);

    AVPacket *pkt = av_packet_alloc();
    AVFrame *frame = av_frame_alloc();
    AVFrame *rgb = NULL;
    uint8_t *buf = NULL;
    struct SwsContext *sws = NULL;

    int scanned = 0, darkCount = 0;
    double firstNonDark = -1;
    while (scanned < 120 && av_read_frame(fmt, pkt) >= 0) {
      if (pkt->stream_index != vs) { av_packet_unref(pkt); continue; }
      if (avcodec_send_packet(cc, pkt) >= 0) {
        while (scanned < 120) {
          int ret = avcodec_receive_frame(cc, frame);
          if (ret == AVERROR(EAGAIN) || ret < 0) break;
          scanned++;
          if (!rgb) {
            int tw = 72;
            if (tw > frame->width) tw = frame->width;
            int th = (int)lround((double)tw * frame->height / frame->width);
            rgb = av_frame_alloc();
            rgb->format = AV_PIX_FMT_RGBA; rgb->width = tw; rgb->height = th;
            buf = av_malloc(av_image_get_buffer_size(rgb->format, tw, th, 1));
            av_image_fill_arrays(rgb->data, rgb->linesize, buf, rgb->format, tw, th, 1);
            sws = sws_getContext(frame->width, frame->height, frame->format, tw, th,
                                 rgb->format, SWS_BILINEAR, NULL, NULL, NULL);
          }
          sws_scale(sws, (const uint8_t *const *)frame->data, frame->linesize, 0, frame->height,
                    rgb->data, rgb->linesize);
          double b = frameBrightness(rgb);
          if (b < 12.0) { darkCount++; } else if (firstNonDark < 0) { firstNonDark = b; }
          if (scanned <= 12 || b >= 12.0) {
            printf("  frame %2d  brightness=%6.1f  %s\n", scanned, b, b < 12.0 ? "DARK" : "ok");
          }
          if (b >= 12.0) break;
        }
      }
      av_packet_unref(pkt);
      if (firstNonDark >= 0) break;
    }
    printf("  => scanned=%d dark=%d firstNonDarkBrightness=%.1f\n\n", scanned, darkCount, firstNonDark);

    av_freep(&buf); av_frame_free(&rgb); av_frame_free(&frame); av_packet_free(&pkt);
    sws_freeContext(sws); avcodec_free_context(&cc); avformat_close_input(&fmt);
  }
  return 0;
}