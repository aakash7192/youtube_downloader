import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/download_item.dart';
import '../services/download_manager.dart';
import '../services/share_receiver.dart';
import '../services/youtube_service.dart';
import '../utils/format.dart';

class DownloadScreen extends StatefulWidget {
  const DownloadScreen({
    super.key,
    required this.youtube,
    required this.manager,
    required this.onSharedLink,
  });

  final YoutubeService youtube;
  final DownloadManager manager;

  /// Called when a link arrives from the share sheet, so the shell can show
  /// this tab.
  final VoidCallback onSharedLink;

  @override
  State<DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<DownloadScreen> {
  final _controller = TextEditingController();
  bool _loading = false;
  String? _error;
  VideoDetails? _details;

  @override
  void initState() {
    super.initState();
    ShareReceiver.listen((text) {
      widget.onSharedLink();
      _controller.text = text;
      _fetch();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) return;
    _controller.text = text;
    _fetch();
  }

  Future<void> _fetch() async {
    FocusScope.of(context).unfocus();
    final id = YoutubeService.parseVideoId(_controller.text);
    if (id == null) {
      setState(() {
        _error = 'That does not look like a YouTube video link.';
        _details = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _details = null;
    });
    try {
      final details = await widget.youtube.fetch(id);
      if (!mounted) return;
      setState(() => _details = details);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Could not load this video.\n\n$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _download(DownloadOption option) {
    widget.manager.start(_details!.video, option);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Downloading ${option.title}…')));
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: CustomScrollView(
        slivers: [
          SliverAppBar.large(
            title: const Text('YT Downloader'),
            actions: [
              ListenableBuilder(
                listenable: widget.manager,
                builder: (context, _) =>
                    widget.manager.tasks.any((t) => !t.isActive)
                    ? IconButton(
                        tooltip: 'Clear finished',
                        icon: const Icon(Icons.clear_all),
                        onPressed: widget.manager.clearFinished,
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverToBoxAdapter(child: _urlField()),
          ),
          SliverToBoxAdapter(
            child: ListenableBuilder(
              listenable: widget.manager,
              builder: (context, _) => Column(
                children: [
                  for (final t in widget.manager.tasks)
                    _TaskTile(task: t, manager: widget.manager),
                ],
              ),
            ),
          ),
          if (_loading)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              ),
            ),
          if (_error != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _error!,
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ),
          if (_details != null) ..._detailSlivers(_details!),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  Widget _urlField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _controller,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _fetch(),
          decoration: InputDecoration(
            hintText: 'Paste a YouTube link',
            border: const OutlineInputBorder(),
            prefixIcon: const Icon(Icons.link),
            suffixIcon: IconButton(
              tooltip: 'Clear',
              icon: const Icon(Icons.close),
              onPressed: () => setState(() {
                _controller.clear();
                _details = null;
                _error = null;
              }),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _loading ? null : _paste,
                icon: const Icon(Icons.content_paste),
                label: const Text('Paste'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: _loading ? null : _fetch,
                icon: const Icon(Icons.search),
                label: const Text('Get video'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  List<Widget> _detailSlivers(VideoDetails details) {
    final video = details.video;
    final theme = Theme.of(context);
    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(title, style: theme.textTheme.titleSmall),
    );
    List<Widget> optionTiles(OptionKind kind) => [
      for (final o in details.options.where((o) => o.kind == kind))
        ListTile(
          leading: Icon(
            kind == OptionKind.audio
                ? Icons.music_note
                : kind == OptionKind.merged
                ? Icons.hd
                : Icons.movie,
          ),
          title: Text(o.title),
          subtitle: Text(o.subtitle),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(formatBytes(o.sizeBytes)),
              const SizedBox(width: 8),
              const Icon(Icons.download),
            ],
          ),
          onTap: () => _download(o),
        ),
    ];

    final merged = optionTiles(OptionKind.merged);
    final muxed = optionTiles(OptionKind.muxed);
    final audio = optionTiles(OptionKind.audio);

    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Image.network(
                    video.thumbnails.highResUrl,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) =>
                        Container(color: theme.colorScheme.surfaceContainer),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(video.title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                [
                  video.author,
                  formatDuration(video.duration),
                ].where((s) => s.isNotEmpty).join(' · '),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      SliverList.list(
        children: [
          if (merged.isNotEmpty) ...[section('Video · HD'), ...merged],
          if (muxed.isNotEmpty) ...[section('Video · single file'), ...muxed],
          if (audio.isNotEmpty) ...[section('Audio only'), ...audio],
          if (details.options.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No downloadable streams found for this video.'),
            ),
        ],
      ),
    ];
  }
}

class _TaskTile extends StatelessWidget {
  const _TaskTile({required this.task, required this.manager});

  final DownloadTask task;
  final DownloadManager manager;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final String status;
    switch (task.status) {
      case TaskStatus.downloading:
        status = task.totalBytes > 0
            ? '${formatBytes(task.receivedBytes)} / ${formatBytes(task.totalBytes)}'
            : formatBytes(task.receivedBytes);
      case TaskStatus.merging:
        status = 'Merging video and audio…';
      case TaskStatus.done:
        status = 'Saved to Library';
      case TaskStatus.failed:
        status = task.error ?? 'Failed';
      case TaskStatus.cancelled:
        status = 'Cancelled';
    }
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(
                        '${task.label} · $status',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: task.status == TaskStatus.failed
                              ? theme.colorScheme.error
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
                if (task.isActive)
                  IconButton(
                    tooltip: 'Cancel',
                    icon: const Icon(Icons.stop_circle_outlined),
                    onPressed: task.status == TaskStatus.downloading
                        ? () => manager.cancel(task)
                        : null,
                  )
                else
                  IconButton(
                    tooltip: 'Dismiss',
                    icon: Icon(
                      task.status == TaskStatus.done
                          ? Icons.check_circle
                          : Icons.close,
                    ),
                    onPressed: () => manager.dismiss(task),
                  ),
              ],
            ),
            if (task.isActive)
              Padding(
                padding: const EdgeInsets.only(right: 12, top: 4),
                child: LinearProgressIndicator(
                  value: task.status == TaskStatus.merging
                      ? null
                      : task.progress,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
