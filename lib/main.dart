import 'package:maittx/page/responsive_layout.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:maittx/page/song_list_page.dart';
import 'package:maittx/page/profile_page.dart';
import 'package:maittx/page/music_page.dart';
import 'package:maittx/page/settings_page.dart';
import 'package:maittx/services/navigation/route_observer.dart';
import 'package:just_audio_background/just_audio_background.dart';

Future<void> main() async {
  // 添加全局错误处理
  FlutterError.onError = (FlutterErrorDetails details) {
    // 忽略鼠标事件相关的断言错误
    if (details.exception.toString().contains('mouse_tracker.dart') ||
        details.exception.toString().contains('PointerAddedEvent') ||
        details.exception.toString().contains('PointerRemovedEvent') ||
        details.exception.toString().contains('Failed assertion')) {
      return;
    }
    // 其他错误正常处理
    FlutterError.presentError(details);
  };

  WidgetsFlutterBinding.ensureInitialized(); // 确保Flutter绑定已初始化
  if (!kIsWeb) {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.maittx.music.channel.audio',
      androidNotificationChannelName: '音乐播放',
      // audio_service 断言要求：当 androidStopForegroundOnPause 为 false 时
      // androidNotificationOngoing 必须为 false（前台服务常驻本身即保持通知常驻），
      // 否则 Debug 模式下会抛出 AssertionError 导致 runApp() 未执行而白屏。
      androidNotificationOngoing: false,
      // Android 12+ 在后台（例如从通知点播放）重新拉起前台服务可能抛出
      // ForegroundServiceStartNotAllowedException；Android 17 的“后台音频
      // 强化”进一步要求后台播放期间前台服务持续处于前台状态，否则播放
      // 会被系统静默抑制。这里保持暂停时不退出前台服务，保证从通知/
      // 锁屏恢复播放时通知与播放均正常（音乐类应用的标准配置）。
      androidStopForegroundOnPause: false,
    );
  }
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // no-op
  }

  // 应用程序的根小部件
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'maittx',
      theme: ThemeData(
        // 应用主题设置
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('en', ''),
        Locale('zh', 'CN'),
        Locale('zh', 'TW'),
      ],
      navigatorObservers: [routeObserver],
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _selectedIndex = 0;
  String _currentSongListTitle = '歌曲列表'; // 动态的歌曲列表标题

  // 用于访问SongListPageState的GlobalKey
  final GlobalKey<SongListPageState> _songListPageKey =
      GlobalKey<SongListPageState>();
  final GlobalKey<State<ProfilePage>> _profilePageKey =
      GlobalKey<State<ProfilePage>>();

  // 处理歌曲列表搜索状态变化
  void _onSongListSearchStateChanged(String newTitle) {
    setState(() {
      _currentSongListTitle = newTitle;
    });
  }

  // 页面选项列表（动态构建）
  List<Widget> get _widgetOptions => <Widget>[
    SongListPage(
      key: _songListPageKey,
      onSearchStateChanged: _onSongListSearchStateChanged,
    ),
    const MusicPage(),
    ProfilePage(key: _profilePageKey),
  ];

  static const _appBarTitles = ['歌曲列表', '听歌', '个人中心'];

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  // 获取当前页面的标题
  String _getCurrentTitle() {
    if (_selectedIndex == 0) {
      return _currentSongListTitle; // 歌曲列表页面使用动态标题
    } else {
      return _appBarTitles[_selectedIndex];
    }
  }

  @override
  Widget build(BuildContext context) {
    const navItems = <BottomNavigationBarItem>[
      BottomNavigationBarItem(icon: Icon(Icons.music_note), label: '歌曲'),
      BottomNavigationBarItem(icon: Icon(Icons.headphones), label: '听歌'),
      BottomNavigationBarItem(icon: Icon(Icons.person), label: '我的'),
    ];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Text(_getCurrentTitle()),
        actions: <Widget>[
          if (_selectedIndex == 2)
            IconButton(
              icon: const Icon(Icons.settings),
              tooltip: '设置',
              onPressed: () {
                Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => const SettingsPage()));
              },
            ),
          if (_selectedIndex == 0)
            IconButton(
              icon: const Icon(Icons.camera_alt_outlined),
              tooltip: '拍照 / 识图搜歌',
              onPressed: () {
                _songListPageKey.currentState?.openPhotoSongSearch();
              },
            ),
          if (_selectedIndex == 0)
            GestureDetector(
              onTap: () {
                _songListPageKey.currentState?.toggleFilterOptionsVisibility();
              },
              onLongPress: () {
                _songListPageKey.currentState?.resetAllSearchOptions();
              },
              child: Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                child: const Icon(Icons.search),
              ),
            ),
        ],
      ),
      body: ResponsiveNavigationBody(
        items: navItems,
        selectedIndex: _selectedIndex,
        onSelected: _onItemTapped,
        child: IndexedStack(index: _selectedIndex, children: _widgetOptions),
      ),
      bottomNavigationBar:
          MediaQuery.sizeOf(context).width >= ResponsiveBreakpoints.tablet
          ? null
          : BottomNavigationBar(
              items: navItems,
              currentIndex: _selectedIndex,
              selectedItemColor: Colors.blue,
              unselectedItemColor: Colors.black,
              onTap: _onItemTapped,
            ),
    );
  }
}
