import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart' as wm;

/// Desktop window frame abstraction.
///
/// The production [WindowManagerController] delegates to the `window_manager`
/// plugin: the native title bar is hidden, the brand block doubles as a
/// drag-to-move area, and minimize / maximize-restore / close are rendered
/// inside the Flutter title bar.
///
/// [NoopWindowController] keeps widget tests and non-desktop builds free of any
/// native window channel: tests assert component state (buttons, gesture
/// handlers, maximized icon swap) only and never touch a real window.
abstract class AppWindowController {
  const AppWindowController();

  /// Apply the hidden-title-bar frame before the first frame is shown.
  Future<void> initialize();

  /// Collapse the window to the taskbar.
  Future<void> minimize();

  /// Toggle between maximized and restored.
  Future<void> toggleMaximize();

  /// Request the window to close.
  Future<void> closeWindow();

  /// Begin dragging the window from a pointer-down on the title bar.
  Future<void> startDrag();

  /// Whether the native window is currently maximized.
  Future<bool> isMaximized();

  /// Subscribe to maximize / restore transitions driven by the native frame.
  void onMaximizedChanged(ValueChanged<bool> callback);
}

/// Headless / non-desktop implementation. Maximized state lives in the
/// controller so widget tests can exercise the maximized icon swap without a
/// real native window.
class NoopWindowController extends AppWindowController {
  NoopWindowController();

  bool _maximized = false;
  ValueChanged<bool>? _callback;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> minimize() async {}

  @override
  Future<void> toggleMaximize() async {
    _maximized = !_maximized;
    _callback?.call(_maximized);
  }

  @override
  Future<void> closeWindow() async {}

  @override
  Future<void> startDrag() async {}

  @override
  Future<bool> isMaximized() async => _maximized;

  @override
  void onMaximizedChanged(ValueChanged<bool> callback) {
    _callback = callback;
  }
}

/// Production delegate around the `window_manager` plugin.
///
/// Channel calls are wrapped so a headless test runner (where no native plugin
/// channel is registered) degrades to a no-op instead of throwing
/// [MissingPluginException]; on the desktop runner the real frame receives
/// every command.
class WindowManagerController extends AppWindowController with wm.WindowListener {
  WindowManagerController();

  final wm.WindowManager _manager = wm.WindowManager.instance;
  bool _maximized = false;
  ValueChanged<bool>? _callback;

  @override
  Future<void> initialize() async {
    try {
      await _manager.ensureInitialized();
      await _manager.setTitleBarStyle(wm.TitleBarStyle.hidden);
      _manager.addListener(this);
    } on MissingPluginException {
      // No native channel on headless tests / unsupported platforms.
    }
  }

  @override
  Future<void> minimize() async {
    try {
      await _manager.minimize();
    } on MissingPluginException {
      // Ignore on non-desktop / test runner.
    }
  }

  @override
  Future<void> toggleMaximize() async {
    try {
      if (await _manager.isMaximized()) {
        await _manager.unmaximize();
      } else {
        await _manager.maximize();
      }
    } on MissingPluginException {
      // Ignore on non-desktop / test runner.
    }
  }

  @override
  Future<void> closeWindow() async {
    try {
      await _manager.close();
    } on MissingPluginException {
      // Ignore on non-desktop / test runner.
    }
  }

  @override
  Future<void> startDrag() async {
    try {
      await _manager.startDragging();
    } on MissingPluginException {
      // Ignore on non-desktop / test runner.
    }
  }

  @override
  Future<bool> isMaximized() async {
    try {
      return await _manager.isMaximized();
    } on MissingPluginException {
      return false;
    }
  }

  @override
  void onMaximizedChanged(ValueChanged<bool> callback) {
    _callback = callback;
  }

  @override
  void onWindowMaximize() {
    _maximized = true;
    _callback?.call(_maximized);
  }

  @override
  void onWindowUnmaximize() {
    _maximized = false;
    _callback?.call(_maximized);
  }
}
