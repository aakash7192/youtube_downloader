import 'package:material_ui/material_ui.dart';

import 'screens/download_screen.dart';
import 'screens/library_screen.dart';
import 'services/download_manager.dart';
import 'services/storage_service.dart';
import 'services/youtube_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final youtube = YoutubeService();
  final manager = DownloadManager(youtube, StorageService())..load();
  runApp(App(youtube: youtube, manager: manager));
}

class App extends StatelessWidget {
  const App({super.key, required this.youtube, required this.manager});

  final YoutubeService youtube;
  final DownloadManager manager;

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.red, brightness: b),
      useMaterial3: true,
    );
    return MaterialApp(
      title: 'YT Downloader',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: HomeShell(youtube: youtube, manager: manager),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.youtube, required this.manager});

  final YoutubeService youtube;
  final DownloadManager manager;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          DownloadScreen(
            youtube: widget.youtube,
            manager: widget.manager,
            onSharedLink: () => setState(() => _index = 0),
          ),
          LibraryScreen(manager: widget.manager),
        ],
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: widget.manager,
        builder: (context, _) {
          final active = widget.manager.tasks.where((t) => t.isActive).length;
          return NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            destinations: [
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: active > 0,
                  label: Text('$active'),
                  child: const Icon(Icons.download_outlined),
                ),
                selectedIcon: const Icon(Icons.download),
                label: 'Download',
              ),
              const NavigationDestination(
                icon: Icon(Icons.video_library_outlined),
                selectedIcon: Icon(Icons.video_library),
                label: 'Library',
              ),
            ],
          );
        },
      ),
    );
  }
}
