import 'dart:io';
import 'dart:typed_data';

import 'package:lime_player/src/bass/bass_player.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:lime_player/src/rust/api/tag_reader.dart';
import 'package:lime_player/src/rust/api/smtc_flutter.dart'; // 新增SMTC导入
import 'package:lime_player/src/rust/frb_generated.dart';

void main() async {
  await RustLib.init();
  runApp(const AppEntry());
}

double _volume = 1.0;

class AppEntry extends StatelessWidget {
  const AppEntry({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      home: Home(),
    );
  }
}

class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final bassPlayer = BassPlayer();
  SmtcFlutter? _smtcFlutter; // 新增SMTC实例
  double length = double.maxFinite; // 音频总时长
  var filename = "None";
  Uint8List? _albumArt; // 专辑封面
  String? _lyric; // 歌词
  String? _audioInfo; // 音频详细信息
  
  // 新增元数据字段
  String? _title;
  String? _artist;
  String? _album;

  @override
  void initState() {
    super.initState();
    _initSmtc();
  }

  // 初始化SMTC
  Future<void> _initSmtc() async {
    try {
      _smtcFlutter = SmtcFlutter();
      _smtcFlutter?.subscribeToControlEvents().listen((event) {
        print("SMTC Control Event: $event");
        // 处理媒体控制事件
        switch (event) {
          case SMTCControlEvent.play:
            bassPlayer.start();
            break;
          case SMTCControlEvent.pause:
            bassPlayer.pause();
            break;
          case SMTCControlEvent.previous:
            // 上一曲逻辑
            break;
          case SMTCControlEvent.next:
            // 下一曲逻辑
            break;
          default:
            break;
        }
      });
    } catch (e) {
      print("SMTC初始化错误: $e");
    }
  }

  Future<void> _pickAudioFile() async {
    await _cleanTempAudio();
    try {
      FilePickerResult? result = await FilePicker.platform.pickFiles(type: FileType.audio);
      if (result == null || result.files.single.path == null) return;

      String originalPath = result.files.single.path!;
      print("原始路径：$originalPath");

      // 获取临时目录
      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/temp_audio_${DateTime.now().millisecondsSinceEpoch}.mp3');

      // 复制文件到临时目录
      await File(originalPath).copy(tempFile.path);
      print("临时路径：${tempFile.path}");

      // 使用临时路径加载音频
      bassPlayer.setSource(tempFile.path);

      if (bassPlayer.length == double.maxFinite) {
        throw FormatException("无法加载音频文件");
      }

      setState(() {
        filename = path.basename(originalPath);
        length = bassPlayer.length;
        // 从文件名提取简单元数据（实际应用中应从音频标签读取）
        _extractSimpleMetadata(filename);
      });

      await _loadAudioInfo(originalPath); // 元数据仍用原始路径
      _printAudioDetails(originalPath, length);
      
      // 更新SMTC显示
      _updateSmtcDisplay(originalPath);
    } catch (e) {
      print("文件选择错误：$e");
      setState(() => _audioInfo = "错误：$e");
    }
  }

  // 从文件名简单提取元数据（实际应从标签读取）
  void _extractSimpleMetadata(String filename) {
    // 这里只是示例，实际应用中应该通过音频标签读取
    List<String> parts = filename.split('-');
    if (parts.length >= 2) {
      setState(() {
        _artist = parts[0].trim();
        _title = parts.sublist(1).join('-').replaceAll(RegExp(r'\.mp3$'), '').trim();
        _album = "未知专辑";
      });
    } else {
      setState(() {
        _title = filename.replaceAll(RegExp(r'\.mp3$'), '');
        _artist = "未知艺术家";
        _album = "未知专辑";
      });
    }
  }

  // 更新SMTC显示
  Future<void> _updateSmtcDisplay(String audioPath) async {
    if (_smtcFlutter != null && _title != null && _artist != null && _album != null) {
      try {
        await _smtcFlutter?.updateDisplay(
          title: _title!,
          artist: _artist!,
          album: _album!,
          duration: (length * 1000).toInt(), // 转换为毫秒
          path: audioPath,
        );
        // 更新播放状态
        await _smtcFlutter?.updateState(state: SMTCState.paused);
      } catch (e) {
        print("更新SMTC显示错误: $e");
      }
    }
  }

  Future<void> _cleanTempAudio() async {
    final tempDir = await getTemporaryDirectory();
    final tempFiles = tempDir.listSync().where((f) => f.path.contains('temp_audio'));
    for (final file in tempFiles) {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  // 加载音频附加信息
  Future<void> _loadAudioInfo(String audioPath) async {
    try {
      // 获取专辑封面
      final albumArt = await getPictureFromPath(
        path: audioPath,
        width: 1500,
        height: 1500,
      );

      // 获取歌词
      final lyric = await getLyricFromPath(path: audioPath);

      // 构建基本信息字符串
      final info = """
文件路径: $audioPath
时长: ${formatDuration(length)}
音量: ${(_volume * 100).toStringAsFixed(0)}%
文件名: $filename
标题: ${_title ?? "未知"}
艺术家: ${_artist ?? "未知"}
专辑: ${_album ?? "未知"}
""";

      setState(() {
        _albumArt = albumArt;
        _lyric = lyric;
        _audioInfo = info;
      });
    } catch (e) {
      setState(() {
        _audioInfo = "加载信息出错: $e";
      });
      print("信息加载错误: $e");
    }
  }

  // 打印详细信息到控制台（测试用）
  void _printAudioDetails(String path, double duration) {
    print("===== 音频详细信息 =====");
    print("文件路径: $path");
    print("文件名: $filename");
    print("标题: ${_title ?? "未知"}");
    print("艺术家: ${_artist ?? "未知"}");
    print("专辑: ${_album ?? "未知"}");
    print("时长: ${formatDuration(duration)}");
    print("音量: ${(_volume * 100).toStringAsFixed(0)}%");
    print("是否有专辑封面: ${_albumArt != null ? "是" : "否"}");
    print("是否有歌词: ${_lyric != null && _lyric!.isNotEmpty ? "是" : "否"}");
    print("======================");
  }

  // 格式化时长
  String formatDuration(double seconds) {
    if (seconds == double.maxFinite) return "0:00";
    var minutes = seconds ~/ 60;
    var secs = seconds.truncate() % 60;
    return "$minutes:${secs.toString().padLeft(2, '0')}";
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("音频播放器 - 功能验证"),
      ),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(height: 40),

            // 选择音乐按钮
            ElevatedButton(
              onPressed: _pickAudioFile,
              child: const Text("选择音乐文件"),
            ),
            const SizedBox(height: 20),

            // 专辑封面显示
            if (_albumArt != null)
              Image.memory(
                _albumArt!,
                width: 400,
                height: 400,
                fit: BoxFit.cover,
              )
            else
              const Icon(Icons.music_note, size: 200, color: Colors.grey),

            const SizedBox(height: 16),
            
            // 元数据显示
            if (_title != null)
              Text(
                _title!,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              
            if (_artist != null)
              Text(
                _artist!,
                style: const TextStyle(fontSize: 16, color: Colors.grey),
                textAlign: TextAlign.center,
              ),
              
            if (_album != null)
              Text(
                _album!,
                style: const TextStyle(fontSize: 14, color: Colors.grey),
                textAlign: TextAlign.center,
              ),

            // 音频详细信息
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Text(
                _audioInfo ?? "未选择音乐文件",
                style: const TextStyle(fontSize: 14),
                textAlign: TextAlign.left,
              ),
            ),

            // 歌词预览
            if (_lyric != null && _lyric!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text("歌词预览:", style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Text(
                      _lyric!.length > 200 
                          ? "${_lyric!.substring(0, 200)}..." 
                          : _lyric!,
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              ),

            Padding(
              padding: const EdgeInsets.only(
                left: 16.0,
                right: 16.0,
                bottom: 4.0,
                top: 16.0,
              ),
              child: StreamBuilder(
                stream: bassPlayer.positionStream,
                builder: (context, snapshot) {
                  var position = snapshot.data ?? 0.0;
                  return LinearProgressIndicator(
                    value: length == double.maxFinite ? 0 : position / length,
                  );
                },
              ),
            ),

            Padding(
              padding: const EdgeInsets.only(
                left: 16.0,
                right: 16.0,
                bottom: 16.0,
                top: 4.0,
              ),
              child: StreamBuilder(
                stream: bassPlayer.positionStream,
                builder: (context, snapshot) {
                  var position = snapshot.data ?? 0.0;
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(formatDuration(position)),
                      Text(formatDuration(length)),
                    ],
                  );
                },
              ),
            ),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Row(
                children: [
                  const Icon(Icons.volume_down),
                  Expanded(
                    child: Slider(
                      value: _volume,
                      min: 0.0,
                      max: 1.0,
                      divisions: 10,
                      onChanged: (value) {
                        setState(() {
                          _volume = value;
                        });
                        bassPlayer.volume = value;
                      },
                    ),
                  ),
                  const Icon(Icons.volume_up),
                ],
              ),
            ),

            StreamBuilder(
              stream: bassPlayer.playerStateStream,
              builder: (context, snapshot) {
                var playerState = snapshot.data ?? PlayerState.unknown;
                return IconButton.filled(
                  iconSize: 48,
                  onPressed: () async {
                    if (playerState == PlayerState.paused ||
                        playerState == PlayerState.stopped ||
                        playerState == PlayerState.completed) {
                      bassPlayer.start();
                      await _smtcFlutter?.updateState(state: SMTCState.playing);
                    } else {
                      bassPlayer.pause();
                      await _smtcFlutter?.updateState(state: SMTCState.paused);
                    }
                  },
                  icon: Icon(
                    playerState == PlayerState.paused ||
                            playerState == PlayerState.stopped ||
                            playerState == PlayerState.completed
                        ? Icons.play_arrow
                        : Icons.pause,
                  ),
                );
              },
            ),

            // SMTC控制事件显示
            const Padding(
              padding: EdgeInsets.all(16.0),
              child: Text(
                "SMTC控制事件会显示在控制台",
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),

            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _smtcFlutter?.close();
    super.dispose();
  }
}