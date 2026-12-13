import 'dart:io';

import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';

import '../models/download_item.dart';
import '../services/download_manager.dart';
import '../services/storage_service.dart';
import '../utils/format.dart';

class LibraryScreen extends StatelessWidget {
  const LibraryScreen({super.key, required this.manager});

  final DownloadManager manager;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListenableBuilder(
        listenable: manager,
        builder: (context, _) {
          final items = manager.library;
          return CustomScrollView(
            slivers: [
              const SliverAppBar.large(title: Text('Library')),
              if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        'Finished downloads appear here.\n\n'
                        '${Platform.isIOS ? 'Files are also in the Files app › On My iPhone › YT Downloader.' : 'Files are saved to Download/${StorageService.folderName}.'}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (context, i) =>
                      _LibraryTile(item: items[i], manager: manager),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _LibraryTile extends StatelessWidget {
  const _LibraryTile({required this.item, required this.manager});

  final DownloadItem item;
  final DownloadManager manager;

  void _snack(BuildContext context, String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _open(BuildContext context) async {
    final result = await OpenFilex.open(item.filePath);
    if (result.type != ResultType.done && context.mounted) {
      _snack(context, 'Cannot open file: ${result.message}');
    }
  }

  Future<void> _share() async {
    await SharePlus.instance.share(
      ShareParams(files: [XFile(item.filePath)], subject: item.title),
    );
  }

  Future<void> _saveToGallery(BuildContext context) async {
    try {
      if (!await Gal.hasPermission(toAlbum: true)) {
        await Gal.requestPermission(toAlbum: true);
      }
      await Gal.putVideo(item.filePath, album: StorageService.folderName);
      if (context.mounted) _snack(context, 'Saved to Photos');
    } on GalException catch (e) {
      if (context.mounted) _snack(context, 'Could not save: ${e.type.message}');
    }
  }

  Future<void> _delete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete download?'),
        content: Text(item.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) await manager.delete(item);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      onTap: () => _open(context),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 96,
          height: 54,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.network(
                item.thumbnailUrl,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    Container(color: theme.colorScheme.surfaceContainer),
              ),
              if (item.isAudio)
                Container(
                  color: Colors.black45,
                  child: const Icon(Icons.music_note, color: Colors.white),
                ),
            ],
          ),
        ),
      ),
      title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text('${item.label} · ${formatBytes(item.sizeBytes)}'),
      trailing: PopupMenuButton<String>(
        onSelected: (value) {
          switch (value) {
            case 'open':
              _open(context);
            case 'share':
              _share();
            case 'gallery':
              _saveToGallery(context);
            case 'delete':
              _delete(context);
          }
        },
        itemBuilder: (context) => [
          const PopupMenuItem(value: 'open', child: Text('Open')),
          const PopupMenuItem(value: 'share', child: Text('Share / Save to…')),
          if (!item.isAudio && !item.filePath.endsWith('.webm'))
            const PopupMenuItem(
              value: 'gallery',
              child: Text('Save to Photos'),
            ),
          const PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    );
  }
}
