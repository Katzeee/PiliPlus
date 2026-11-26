import 'dart:io';

import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/services/logger.dart';
import 'package:PiliPlus/utils/share_utils.dart';
import 'package:ffmpeg_kit_flutter_new_full/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_full/return_code.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:share_plus/share_plus.dart';

/// ffmpeg_kit 验证用：列出编码器，从当前位置导出 3 秒 mp4 与 gif 并分享
abstract final class FfmpegProbe {
  static Future<void> run({
    required String dir,
    required String videoUrl,
    required String? audioUrl,
    required double start,
  }) async {
    final watch = Stopwatch()..start();
    final report = StringBuffer('[ffmpeg probe] ${Platform.operatingSystem}\n');
    try {
      final encoders = await FFmpegKit.executeWithArguments([
        '-hide_banner',
        '-encoders',
      ]);
      final out = await encoders.getOutput() ?? '';
      final h264 = Platform.isAndroid ? 'h264_mediacodec' : 'h264_videotoolbox';
      for (final name in [h264, 'aac', 'gif', 'libopenh264']) {
        report.writeln('$name: ${out.contains(' $name ')}');
      }
      report.writeln('encoders in ${watch.elapsedMilliseconds}ms');
      SmartDialog.showToast('编码器检测完成，开始导出');

      final headers = ['-headers', 'Referer: ${HttpString.baseUrl}\r\n'];
      final ua = ['-user_agent', BrowserUa.pc];
      final ss = ['-ss', start.toStringAsFixed(3)];
      final hasAudio = audioUrl != null && audioUrl.isNotEmpty;

      final mp4 = '$dir/probe_${DateTime.now().millisecondsSinceEpoch}.mp4';
      watch.reset();
      final mp4Session = await FFmpegKit.executeWithArguments([
        '-hide_banner',
        '-y',
        ...headers,
        ...ua,
        ...ss,
        '-i',
        videoUrl,
        if (hasAudio) ...[...headers, ...ua, ...ss, '-i', audioUrl],
        '-map',
        '0:v:0',
        if (hasAudio) ...['-map', '1:a:0'],
        '-t',
        '3',
        '-vf',
        'scale=trunc(iw/2)*2:trunc(ih/2)*2',
        '-c:v',
        h264,
        '-pix_fmt',
        'nv12',
        '-b:v',
        '4M',
        '-g',
        '60',
        if (Platform.isAndroid) ...['-bf', '0'] else ...['-allow_sw', '0'],
        if (hasAudio) ...['-c:a', 'aac', '-b:a', '128k'],
        '-movflags',
        '+faststart',
        '-f',
        'mp4',
        mp4,
      ]);
      final mp4Ok = ReturnCode.isSuccess(await mp4Session.getReturnCode());
      report.writeln(
        'mp4: $mp4Ok in ${watch.elapsedMilliseconds}ms, '
        '${mp4Ok ? File(mp4).lengthSync() : 0} bytes',
      );
      if (!mp4Ok) report.writeln(await mp4Session.getAllLogsAsString());

      final gif = '$dir/probe_${DateTime.now().millisecondsSinceEpoch}.gif';
      watch.reset();
      final gifSession = await FFmpegKit.executeWithArguments([
        '-hide_banner',
        '-y',
        ...headers,
        ...ua,
        ...ss,
        '-i',
        videoUrl,
        '-filter_complex',
        '[0:v:0]trim=duration=3,setpts=PTS-STARTPTS,fps=12,'
            'scale=480:-2:flags=lanczos,split[v][p];'
            '[p]palettegen=stats_mode=diff[pal];'
            '[v][pal]paletteuse=dither=sierra2_4a[out]',
        '-map',
        '[out]',
        '-an',
        '-c:v',
        'gif',
        '-loop',
        '0',
        '-f',
        'gif',
        gif,
      ]);
      final gifOk = ReturnCode.isSuccess(await gifSession.getReturnCode());
      report.writeln(
        'gif: $gifOk in ${watch.elapsedMilliseconds}ms, '
        '${gifOk ? File(gif).lengthSync() : 0} bytes',
      );
      if (!gifOk) report.writeln(await gifSession.getAllLogsAsString());

      logger.i(report.toString());
      SmartDialog.showToast(
        'mp4: ${mp4Ok ? '成功' : '失败'}，gif: ${gifOk ? '成功' : '失败'}，详情见日志',
      );
      if (!mp4Ok && !gifOk) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [
            if (mp4Ok) XFile(mp4, mimeType: 'video/mp4'),
            if (gifOk) XFile(gif, mimeType: 'image/gif'),
          ],
          sharePositionOrigin: await ShareUtils.sharePositionOrigin,
        ),
      );
    } catch (e, s) {
      logger.e('$report', error: e, stackTrace: s);
      SmartDialog.showToast('ffmpeg probe 出错：$e');
    }
  }
}
