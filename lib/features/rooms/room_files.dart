import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:video_player/video_player.dart';

import '../../core/design.dart';
import 'room_controller.dart';

const _types = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
  'pdf': 'application/pdf',
  'txt': 'text/plain',
  'mp4': 'video/mp4',
  'm4a': 'audio/mp4',
  'wav': 'audio/wav',
};

String _extension(RoomData file) => _types.keys.firstWhere(
  (key) => _types[key] == file['media_type'],
  orElse: () => 'bin',
);
String _label(RoomData file) =>
    '${_extension(file).toUpperCase()} · ${((file['byte_size'] ?? 0) / 1000000).toStringAsFixed(2)} MB';
bool _current(RoomData file) =>
    file['expires_at'] == null ||
    DateTime.parse(file['expires_at']).isAfter(DateTime.now());
RoomData? _presentation(RoomController room, RoomData file) =>
    room.presentations.where((p) => p['file_id'] == file['id']).firstOrNull;

class RoomFiles extends StatefulWidget {
  const RoomFiles({super.key, required this.room});
  final RoomController room;
  @override
  State<RoomFiles> createState() => _RoomFilesState();
}

class _RoomFilesState extends State<RoomFiles> {
  bool busy = false;
  RoomController get room => widget.room;
  Future<void> upload() async {
    setState(() => busy = true);
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: _types.keys.toList(),
      );
      if (file == null || !mounted) {
        return;
      }
      final mime = _types[file.extension?.toLowerCase()];
      final limit = room.settings['file_limit_bytes'] as int;
      if (mime == null) {
        await notice(context, 'Unsupported file format.');
        return;
      }
      final bytes = BytesBuilder(copy: false);
      // The native picker can report an unknown length. Bound the stream itself.
      await for (final chunk in file.readAsByteStream()) {
        if (!mounted) {
          return;
        }
        if (bytes.length + chunk.length > limit) {
          await notice(context, 'This room accepts files up to $limit bytes.');
          return;
        }
        bytes.add(chunk);
      }
      if (!mounted) {
        return;
      }
      if (bytes.isEmpty) {
        await notice(context, 'The file is empty.');
        return;
      }
      if (!await confirm(
        context,
        'Share the original file, including any embedded metadata, with this room?',
        'Share',
      )) {
        return;
      }
      if (!mounted || !room.connected) {
        return;
      }
      await room.client.functions.invoke(
        'mosaic-upload',
        headers: {'Content-Type': mime, 'x-mosaic-room': room.id},
        body: bytes.takeBytes(),
      );
      await room.refresh('files');
      if (mounted) {
        await notice(context, 'File shared.');
      }
    } catch (_) {
      if (mounted) {
        await notice(
          context,
          'Upload unavailable. Check your connection, permissions and file format.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final limit = room.settings['file_limit_bytes'] ?? 10000000;
    final downloads = room.settings['allow_download'] == true;
    final files = room.files.where(_current);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 32),
      children: [
        FeatureHeading(
          CupertinoIcons.folder,
          'Files',
          files.isEmpty
              ? 'Share documents and media with your room.'
              : '${files.length} shared in this room',
        ),
        if (room.can('upload_file')) ...[
          Pill(
            label: busy ? 'Uploading…' : 'Share a file',
            onPressed: busy ? null : upload,
            icon: CupertinoIcons.arrow_up_doc,
          ),
          const SizedBox(height: 12),
          Text(
            'JPEG, PNG, WebP, static PDF, text, MP4, M4A or WAV. Up to ${(limit / 1000000).toStringAsFixed(1)} MB. Images up to 4 MP.',
            style: caption,
          ),
        ],
        if (!downloads)
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: Text(
              'The owner has disabled originals. Previews and downloads are unavailable.',
              style: caption,
            ),
          ),
        const SizedBox(height: 20),
        if (files.isEmpty) const Empty('No files shared yet.'),
        for (final file in files)
          LineItem(
            _label(file),
            detail:
                '${_presentation(room, file) == null ? '' : 'Presenting · '}${room.name(file['uploaded_by'] ?? '')}${file['expires_at'] == null ? '' : ' · Expires ${DateTime.parse(file['expires_at']).toLocal().toString().substring(0, 16)}'}',
            leading: Icon(
              _presentation(room, file) != null
                  ? CupertinoIcons.play_fill
                  : CupertinoIcons.doc,
              color: cyan,
            ),
            onTap: !downloads
                ? null
                : () => Navigator.of(context).push(
                    CupertinoPageRoute<void>(
                      builder: (_) => _Viewer(room: room, file: file),
                    ),
                  ),
          ),
      ],
    );
  }
}

class _Viewer extends StatefulWidget {
  const _Viewer({required this.room, required this.file});
  final RoomController room;
  final RoomData file;
  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  RoomController get room => widget.room;
  RoomData get file => widget.file;
  RoomData? get presentation => _presentation(room, file);
  bool get sharing => presentation?['presenter_id'] == room.uid;
  bool get canPresent =>
      room.settings['presenter_mode'] == true &&
      (room.can('edit_room') ||
          room.can('upload_file') &&
              file['uploaded_by'] == room.uid &&
              presentation == null);
  bool get indiv => room.settings['allow_individual_view'] == true;
  bool get allowed =>
      room.connected &&
      room.settings['allow_download'] == true &&
      _current(file) &&
      room.files.any((f) => f['id'] == file['id'] && _current(f));
  late final Future<Uint8List> download;
  Timer? expiry;
  bool follow = true, busy = false, pen = false;
  int myPage = 1;
  double myZoom = 1;
  int get page => following ? presentation!['page_no'] as int : myPage;
  double get zoom =>
      following ? (presentation!['zoom'] as num).toDouble() : myZoom;
  bool get following => presentation != null && (sharing || follow || !indiv);
  bool get control => !busy && (!following || sharing);
  List<List<double>> get marks => !following
      ? []
      : [
          for (final mark in presentation!['annotations'] as List)
            [(mark[0] as num).toDouble(), (mark[1] as num).toDouble()],
        ];

  @override
  void initState() {
    super.initState();
    final expiryTime = DateTime.tryParse(file['expires_at'] ?? '');
    if (expiryTime != null) {
      expiry = Timer(expiryTime.difference(DateTime.now()), () {
        if (mounted) {
          setState(() {});
        }
      });
    }
    download = room.client.storage
        .from('room-files')
        .download(file['object_path']);
  }

  @override
  void dispose() {
    expiry?.cancel();
    super.dispose();
  }

  Future<void> update({
    int? at,
    double? scale,
    List<List<double>>? points,
    bool start = false,
  }) async {
    if (busy || !allowed) {
      return;
    }
    if (!sharing && !start) {
      setState(() {
        myPage = at ?? myPage;
        myZoom = scale ?? myZoom;
      });
      return;
    }
    setState(() => busy = true);
    await attempt(context, () async {
      await room.client.rpc(
        'present_room_file',
        params: {
          'p_file': file['id'],
          'p_page': at ?? page,
          'p_zoom': scale ?? zoom,
          'p_annotations':
              points ??
              (at == null && room.settings['allow_annotations'] == true
                  ? marks
                  : []),
        },
      );
      await room.refresh('presentation');
    });
    if (mounted) {
      setState(() {
        busy = false;
        if (at == 0) {
          pen = false;
        }
      });
    }
  }

  Future<void> save() async {
    if (!allowed) {
      return;
    }
    await attempt(context, () async {
      final bytes = await room.client.storage
          .from('room-files')
          .download(file['object_path']);
      if (!mounted || !allowed) {
        return;
      }
      await FilePicker.saveFile(
        fileName: "Mosaic-${file['id']}.${_extension(file)}",
        bytes: bytes,
        mimeType: file['media_type'],
      );
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: room,
    builder: (context, _) => GlassPage(
      title: _label(file),
      trailing: !allowed
          ? null
          : CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: save,
              child: const Icon(
                CupertinoIcons.arrow_down_doc,
                semanticLabel: 'Save a copy',
              ),
            ),
      child: SafeArea(
        child: !allowed
            ? const Empty('This file is no longer available.')
            : FutureBuilder<Uint8List>(
                future: download,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Empty(
                      'This file cannot be opened. Check that you still have access.',
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: GlassSpinner());
                  }
                  final bytes = snapshot.data!;
                  switch (file['media_type']) {
                    case 'application/pdf':
                      return PdfDocumentViewBuilder(
                        documentRef: PdfDocumentRefData(
                          bytes,
                          sourceName: file['id'],
                        ),
                        loadingBuilder: (_) =>
                            const Center(child: GlassSpinner()),
                        errorBuilder: (_, _, _) =>
                            const Empty('Unsupported or invalid PDF.'),
                        builder: (ctx, doc) {
                          if (doc == null) {
                            return const Center(child: GlassSpinner());
                          }
                          final count = doc.pages.length;
                          if (count == 0) {
                            return const Empty('The document is empty.');
                          }
                          return reader(
                            PdfPageView(
                              document: doc,
                              pageNumber: page.clamp(1, count).toInt(),
                              maximumDpi: 180,
                            ),
                            count,
                          );
                        },
                      );
                    case 'text/plain':
                      final content = utf8.decode(bytes, allowMalformed: true);
                      return reader(
                        SingleChildScrollView(
                          padding: const EdgeInsets.all(16),
                          child: Text(content, style: bodyText),
                        ),
                        1,
                      );
                    case 'video/mp4':
                    case 'audio/mp4':
                    case 'audio/wav':
                      return _LocalClip(
                        bytes: bytes,
                        extension: _extension(file),
                      );
                    default:
                      return reader(
                        Image.memory(
                          bytes,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) =>
                              const Empty('Unsupported image.'),
                        ),
                        1,
                      );
                  }
                },
              ),
      ),
    ),
  );
  Widget reader(Widget content, int pages) {
    final annotate = sharing && room.settings['allow_annotations'] == true;
    final active = pen && annotate;
    final show = indiv || following || canPresent;
    if (!show) {
      return const Empty('Waiting for the presenter.');
    }
    return Column(
      children: [
        if (sharing || canPresent || presentation != null)
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (sharing || canPresent)
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed: busy
                      ? null
                      : () => update(at: sharing ? 0 : page, start: true),
                  child: Text(sharing ? 'Stop presenting' : 'Present'),
                ),
              if (!sharing && presentation != null)
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed: !indiv
                      ? null
                      : () => setState(() {
                          myPage = page;
                          myZoom = zoom;
                          follow = !follow;
                        }),
                  child: Text(
                    !indiv
                        ? 'Following presenter'
                        : follow
                        ? 'View independently'
                        : 'Follow presenter',
                  ),
                ),
              if (annotate) ...[
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: () => setState(() => pen = !pen),
                  child: Icon(
                    CupertinoIcons.pencil,
                    color: active ? cyan : dim,
                    semanticLabel: 'Tap to mark',
                  ),
                ),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  onPressed: busy ? null : () => update(points: []),
                  child: const Text('Clear'),
                ),
              ],
            ],
          ),
        if (active) const Text('Tap a point to highlight it.', style: caption),
        Expanded(
          child: ClipRect(
            child: LayoutBuilder(
              builder: (context, bounds) => InteractiveViewer(
                key: ValueKey((page, zoom)),
                scaleEnabled: false,
                panEnabled: !active && zoom > 1,
                boundaryMargin: EdgeInsets.symmetric(
                  horizontal: bounds.maxWidth * (zoom - 1) / 2,
                  vertical: bounds.maxHeight * (zoom - 1) / 2,
                ),
                child: Transform.scale(
                  scale: zoom,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: !active || busy
                        ? null
                        : (d) {
                            if (marks.length >= 100) {
                              return;
                            }
                            update(
                              points: [
                                ...marks,
                                [
                                  (d.localPosition.dx / bounds.maxWidth)
                                      .clamp(0, 1)
                                      .toDouble(),
                                  (d.localPosition.dy / bounds.maxHeight)
                                      .clamp(0, 1)
                                      .toDouble(),
                                ],
                              ],
                            );
                          },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        content,
                        for (final point in marks)
                          Positioned(
                            left: bounds.maxWidth * point[0] - 6,
                            top: bounds.maxHeight * point[1] - 6,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: cyan,
                                shape: BoxShape.circle,
                                border: Border.all(width: 1.4, color: ink),
                              ),
                              child: const SizedBox.square(dimension: 12),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (pages > 1) ...[
              CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: control && page > 1
                    ? () => update(at: page - 1, scale: 1)
                    : null,
                child: const Icon(
                  CupertinoIcons.chevron_left,
                  semanticLabel: 'Previous page',
                ),
              ),
              Text('$page / $pages', style: bodyText),
              CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: control && page < pages
                    ? () => update(at: page + 1, scale: 1)
                    : null,
                child: const Icon(
                  CupertinoIcons.chevron_right,
                  semanticLabel: 'Next page',
                ),
              ),
            ],
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: control && zoom > 1
                  ? () => update(scale: (zoom - .5).clamp(1, 5).toDouble())
                  : null,
              child: const Icon(
                CupertinoIcons.minus_circle,
                semanticLabel: 'Zoom out',
              ),
            ),
            Text('${(zoom * 100).round()}%', style: caption),
            CupertinoButton(
              padding: EdgeInsets.zero,
              onPressed: control && zoom < 5
                  ? () => update(scale: (zoom + .5).clamp(1, 5).toDouble())
                  : null,
              child: const Icon(
                CupertinoIcons.plus_circle,
                semanticLabel: 'Zoom in',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// Never assign a user-supplied filename or public URL to the native players.
class _LocalClip extends StatefulWidget {
  const _LocalClip({required this.bytes, required this.extension});
  final Uint8List bytes;
  final String extension;
  @override
  State<_LocalClip> createState() => _LocalClipState();
}

class _LocalClipState extends State<_LocalClip> {
  VideoPlayerController? video;
  AudioPlayer? audio;
  Directory? directory;
  late final Future<void> ready;
  late final AppLifecycleListener lifecycle;
  @override
  void initState() {
    super.initState();
    ready = prepare();
    lifecycle = AppLifecycleListener(
      onInactive: () {
        video?.pause();
        audio?.pause();
      },
    );
  }

  Future<void> prepare() async {
    final temp = await getTemporaryDirectory();
    if (!mounted) {
      return;
    }
    directory = await temp.createTemp('mosaic-view-');
    final local = await File(
      '${directory!.path}/original.${widget.extension}',
    ).writeAsBytes(widget.bytes, flush: true);
    if (!mounted) {
      return;
    }
    if (widget.extension == 'mp4') {
      video = VideoPlayerController.file(
        local,
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      await video!.initialize();
    } else {
      audio = AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
      );
      await audio!.setFilePath(local.path);
    }
  }

  Future<void> release() async {
    try {
      await ready;
    } catch (_) {}
    try {
      await video?.dispose();
      await audio?.dispose();
    } finally {
      try {
        await directory?.delete(recursive: true);
      } on FileSystemException {
        /* Temporary cache cleanup is best effort. */
      }
    }
  }

  @override
  void dispose() {
    lifecycle.dispose();
    unawaited(release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: ready,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Empty('This device cannot play the file.');
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: GlassSpinner());
      }
      final player = video;
      if (player != null) {
        return ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: player,
          builder: (context, value, _) => controls(
            AspectRatio(
              aspectRatio: value.aspectRatio,
              child: VideoPlayer(player),
            ),
            value.isPlaying,
            value.position,
            value.duration,
            player.play,
            player.pause,
            player.seekTo,
          ),
        );
      }
      final music = audio!;
      return StreamBuilder<PlayerState>(
        stream: music.playerStateStream,
        builder: (context, _) => StreamBuilder<Duration>(
          stream: music.positionStream,
          builder: (context, snap) => controls(
            const Icon(CupertinoIcons.waveform, size: 84, color: cyan),
            music.playing && music.processingState != ProcessingState.completed,
            snap.data ?? Duration.zero,
            music.duration ?? Duration.zero,
            music.play,
            music.pause,
            music.seek,
          ),
        ),
      );
    },
  );
  Widget controls(
    Widget picture,
    bool playing,
    Duration position,
    Duration duration,
    Future<void> Function() play,
    Future<void> Function() pause,
    Future<void> Function(Duration) seek,
  ) {
    final ms = duration.inMilliseconds;
    return Column(
      children: [
        Expanded(child: Center(child: picture)),
        Text(
          '${position.inMinutes}:${(position.inSeconds % 60).toString().padLeft(2, '0')}',
          style: caption,
        ),
        SizedBox(
          width: double.infinity,
          child: GlassSlider(
            value: ms == 0 ? 0 : (position.inMilliseconds / ms).clamp(0.0, 1.0),
            onChanged: ms == 0
                ? null
                : (v) => seek(Duration(milliseconds: (ms * v).round())),
          ),
        ),
        CupertinoButton(
          onPressed: () => attempt(context, () async {
            if (playing) {
              await pause();
              return;
            }
            if (position >= duration) {
              await seek(Duration.zero);
            }
            await play();
          }),
          child: Icon(
            playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
            size: 42,
            semanticLabel: playing ? 'Pause' : 'Play',
          ),
        ),
        const SizedBox(height: 15),
      ],
    );
  }
}
