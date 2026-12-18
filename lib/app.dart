import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quick_actions/quick_actions.dart';

import 'core/platform/privacy_channel.dart';
import 'state/providers.dart';
import 'state/session.dart';
import 'state/settings.dart';
import 'ui/lock_guard.dart';
import 'ui/screens/folder/folder_screen.dart';
import 'ui/screens/lock/lock_screen.dart';
import 'ui/screens/onboarding/welcome_screen.dart';
import 'ui/theme/app_theme.dart';
import 'ui/widgets/island_logo.dart';

final navigatorKey = GlobalKey<NavigatorState>();

class MemoIsleApp extends ConsumerStatefulWidget {
  const MemoIsleApp({super.key});

  @override
  ConsumerState<MemoIsleApp> createState() => _MemoIsleAppState();
}

class _MemoIsleAppState extends ConsumerState<MemoIsleApp> {
  @override
  void initState() {
    super.initState();
    _initQuickActions();
  }

  /// 长按桌面图标出现的快捷方式。解锁后才会执行（见 HomeShell）。
  Future<void> _initQuickActions() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    const qa = QuickActions();
    try {
      await qa.initialize((type) => ref.read(pendingActionProvider.notifier).set(type));
      await qa.setShortcutItems(const [
        ShortcutItem(type: 'new_record', localizedTitle: '新建记录'),
        ShortcutItem(type: 'search', localizedTitle: '搜索'),
      ]);
    } catch (e) {
      debugPrint('快捷方式初始化失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));

    // 上锁时关闭所有已打开的页面、对话框和底部弹窗。
    ref.listen(sessionProvider.select((s) => s.status), (prev, next) {
      if (prev == VaultStatus.unlocked && next != VaultStatus.unlocked) {
        navigatorKey.currentState?.popUntil((r) => r.isFirst);
      }
    });

    return MaterialApp(
      title: 'MemoIsle',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => AppGuard(child: child!),
      home: const RootGate(),
    );
  }
}

/// 根据保险库状态切换：引导 / 锁屏 / 主界面。
class RootGate extends ConsumerWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(sessionProvider.select((s) => s.status));
    final Widget page = switch (status) {
      VaultStatus.loading => const _Splash(),
      VaultStatus.uninitialized => const WelcomeScreen(),
      VaultStatus.locked => const LockScreen(),
      VaultStatus.unlocked => const FolderScreen(),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      switchInCurve: Curves.easeOutCubic,
      child: KeyedSubtree(key: ValueKey(status), child: page),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: IslandLogo(size: 88)));
}

/// 全局守护：
/// * 切到后台超过设定时间自动上锁；
/// * 前台闲置超过设定时间自动上锁；
/// * 在多任务界面中遮挡内容；
/// * 同步 Android 防截屏开关。
class AppGuard extends ConsumerStatefulWidget {
  const AppGuard({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<AppGuard> createState() => _AppGuardState();
}

class _AppGuardState extends ConsumerState<AppGuard> {
  late final AppLifecycleListener _lifecycle;
  DateTime? _backgroundAt;
  bool _covered = false;
  Timer? _idle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      PrivacyChannel.setSecureScreen(ref.read(settingsProvider).secureScreen);
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _idle?.cancel();
    super.dispose();
  }

  bool get _unlocked => ref.read(sessionProvider).status == VaultStatus.unlocked;

  void _onLifecycle(AppLifecycleState s) {
    final settings = ref.read(settingsProvider);
    switch (s) {
      case AppLifecycleState.inactive:
        if (settings.privacyCover && _unlocked && !LockGuard.suspended) setState(() => _covered = true);
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        if (_unlocked && !LockGuard.suspended) {
          setState(() => _covered = settings.privacyCover);
          _backgroundAt ??= DateTime.now();
          if (settings.autoLockSeconds == 0) ref.read(sessionProvider.notifier).lock();
        }
      case AppLifecycleState.resumed:
        final since = _backgroundAt;
        _backgroundAt = null;
        if (since != null &&
            _unlocked &&
            !LockGuard.suspended &&
            DateTime.now().difference(since).inSeconds >= settings.autoLockSeconds) {
          ref.read(sessionProvider.notifier).lock();
        }
        if (_covered) setState(() => _covered = false);
        _resetIdle();
      case AppLifecycleState.detached:
        break;
    }
  }

  void _resetIdle() {
    _idle?.cancel();
    final minutes = ref.read(settingsProvider).idleLockMinutes;
    if (minutes <= 0 || !_unlocked) return;
    _idle = Timer(Duration(minutes: minutes), () {
      if (_unlocked && !LockGuard.suspended) ref.read(sessionProvider.notifier).lock();
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsProvider.select((s) => s.secureScreen), (_, v) => PrivacyChannel.setSecureScreen(v));
    ref.listen(sessionProvider.select((s) => s.status), (_, s) {
      if (s == VaultStatus.unlocked) {
        _resetIdle();
      } else {
        _idle?.cancel();
        if (_covered) setState(() => _covered = false);
      }
    });

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _resetIdle(),
      child: Stack(
        children: [
          widget.child,
          if (_covered) const Positioned.fill(child: _PrivacyCover()),
        ],
      ),
    );
  }
}

class _PrivacyCover extends StatelessWidget {
  const _PrivacyCover();

  /// 多任务界面中只显示一块纯色和标志，看不到任何内容。
  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: const Center(child: IslandLogo(size: 64)),
      );
}
