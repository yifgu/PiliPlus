import 'dart:async' show StreamSubscription, Timer, unawaited;
import 'dart:convert' show ascii, utf8;
import 'dart:io' show Platform;
import 'dart:math' show max, min;
import 'dart:ui' as ui;

import 'package:PiliPlus/common/assets.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/common/audio_normalization.dart';
import 'package:PiliPlus/models/common/super_resolution_type.dart';
import 'package:PiliPlus/models/common/video/video_type.dart';
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/models/video/play/url.dart';
import 'package:PiliPlus/models_new/video/video_shot/data.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/plugin/pl_player/android_video_output.dart';
import 'package:PiliPlus/plugin/pl_player/media3_playback_backend.dart';
import 'package:PiliPlus/plugin/pl_player/media3_protocol.dart';
import 'package:PiliPlus/plugin/pl_player/media3_session_manager.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/models/data_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/dolby_vision_profile5_mode.dart';
import 'package:PiliPlus/plugin/pl_player/models/double_tap_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/duration.dart';
import 'package:PiliPlus/plugin/pl_player/models/fullscreen_mode.dart';
import 'package:PiliPlus/plugin/pl_player/models/heart_beat_type.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_status.dart';
import 'package:PiliPlus/plugin/pl_player/models/video_fit_type.dart';
import 'package:PiliPlus/plugin/pl_player/mpv_playback_backend.dart';
import 'package:PiliPlus/plugin/pl_player/playback_backend.dart';
import 'package:PiliPlus/plugin/pl_player/utils/danmaku_options.dart';
import 'package:PiliPlus/plugin/pl_player/utils/fullscreen.dart';
import 'package:PiliPlus/plugin/pl_player/widgets/screenshot_layout.dart';
import 'package:PiliPlus/services/service_locator.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/android/android_helper.dart';
import 'package:PiliPlus/utils/android/bindings.g.dart';
import 'package:PiliPlus/utils/asset_utils.dart';
import 'package:PiliPlus/utils/desktop/window_controller.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/extension/box_ext.dart';
import 'package:PiliPlus/utils/extension/native_geometry_ext.dart';
import 'package:PiliPlus/utils/extension/num_ext.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/image_utils.dart';
import 'package:PiliPlus/utils/ios/pip_helper.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/theme_utils.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:archive/archive.dart' show getCrc32;
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:easy_debounce/easy_throttle.dart';
import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/services.dart'
    show DeviceOrientation, HapticFeedback, KeyDownEvent;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:native_device_orientation/native_device_orientation.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi show Size, Rectangle;
import 'package:path/path.dart' as path;
import 'package:screen_brightness_platform_interface/screen_brightness_platform_interface.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

typedef PlayCallback = Future<void>? Function();
typedef PlayOwner = ({String tag, Type? type});

class PlPlayerController with BlockConfigMixin, AudioNormalizationMixin {
  Player? _videoPlayerController;
  VideoController? _videoController;

  static PlPlayerController? _instance;
  @visibleForTesting
  static bool? isAndroidOverride;

  late final MpvPlaybackBackend _mpvBackend;
  StreamSubscription<PlaybackEvent>? _mpvEventSub;
  late final Media3SessionManager _media3SessionManager;
  late final Media3PlaybackBackend _media3Backend;
  StreamSubscription<PlaybackEvent>? _media3EventSub;

  PlayerStatus playerStatus = .paused;
  final RxBool useMedia3 = false.obs;
  final RxBool media3Opening = false.obs;
  final RxBool media3Active = false.obs;
  int _sourceGeneration = 0;
  int _media3SourceGeneration = 0;
  Duration _initialSeekPosition = Duration.zero;
  bool _needsInitialMedia3StatusNotify = false;
  DolbyVisionProfile5Mode _profile5Mode = DolbyVisionProfile5Mode.software;

  PlaybackBackend get activeBackend =>
      useMedia3.value ? _media3Backend : _mpvBackend;
  PlaybackBackendType get backendType => activeBackend.type;
  PlaybackCapabilities get capabilities => activeBackend.capabilities(
    isLive: isLive,
    onlyPlayAudio: onlyPlayAudio.value,
    isDesktop: PlatformUtils.isDesktop,
  );
  Media3SessionState get media3SessionState => _media3SessionManager.state;

  bool get hasPlayer => _playerCount > 0 && (useMedia3.value || hasMpvPlayer);

  bool get hasMpvPlayer => !useMedia3.value && _videoPlayerController != null;

  Duration get currentPosition => useMedia3.value
      ? (_media3Backend.snapshot.position ?? Duration.zero)
      : _videoPlayerController?.state.position ?? Duration.zero;

  final Rx<DataStatus> dataStatus = Rx(.none);

  Duration? seekToPos;
  bool hasToasted = false;
  final RxBool isSeeking = false.obs;

  final RxInt position = RxInt(0);
  final RxInt seekPosition = RxInt(0);
  int get progress =>
      isSeeking.value && hoverDx == null ? seekPosition.value : position.value;

  int get positionInMilliseconds => currentPosition.inMilliseconds;

  final RxInt buffered = RxInt(0);

  final RxInt duration = RxInt(0);

  int durationInMilliseconds = 0;

  void updateDuration(Duration value) {
    duration.value = value.inSeconds;
    durationInMilliseconds = value.inMilliseconds;
  }

  int _playerCount = 0;

  late double lastPlaybackSpeed = 1.0;
  double? _speedBeforeBoost;
  final RxDouble _playbackSpeed = Pref.playSpeedDefault.obs;
  late final RxDouble _longPressSpeed = Pref.longPressSpeedDefault.obs;

  final RxDouble volume = RxDouble(
    PlatformUtils.isDesktop ? Pref.desktopVolume : 1.0,
  );
  final setSystemBrightness = Pref.setSystemBrightness;

  final RxDouble brightness = (-1.0).obs;

  final RxBool showControls = false.obs;

  final RxBool showBrightnessStatus = false.obs;

  final RxBool longPressStatus = false.obs;

  final RxBool controlsLock = false.obs;

  final RxBool isFullScreen = false.obs;
  bool isLive = false;

  bool _isVertical = false;

  final Rx<VideoFitType> videoFit = Rx(.contain);

  late final RxBool continuePlayInBackground =
      Pref.continuePlayInBackground.obs;

  // 记录历史记录
  int? _aid;
  String? _bvid;
  int? cid;
  int? _epid;
  int? _seasonId;
  int? _pgcType;
  VideoType _videoType = VideoType.ugc;
  int _heartDuration = 0;
  int? width;
  int? height;

  late final tryLook = !Accounts.get(AccountType.video).isLogin && Pref.p1080;

  late DataSource dataSource;
  String _mediaTitle = '';

  Timer? _timer;

  Box setting = GStorage.setting;

  // final Durations durations;

  String get bvid => _bvid!;

  /// 视频播放速度
  double get playbackSpeed => _playbackSpeed.value;

  // 长按倍速
  double get longPressSpeed => _longPressSpeed.value;

  /// [videoPlayerController] instance of Player
  Player? get videoPlayerController =>
      hasMpvPlayer ? _videoPlayerController : null;

  /// [videoController] instance of Player
  VideoController? get videoController => _videoController;

  bool isMuted = false;

  /// 听视频
  late final RxBool onlyPlayAudio = false.obs;

  /// 镜像
  late final RxBool flipX = false.obs;

  late final RxBool flipY = false.obs;

  final RxBool isBuffering = true.obs;

  /// 全屏方向
  // ignore: unnecessary_getters_setters
  bool get isVertical => _isVertical;

  set isVertical(bool value) {
    _isVertical = value;
  }

  /// 弹幕开关
  late final RxBool enableShowDanmaku = Pref.enableShowDanmaku.obs;
  late final RxBool enableShowLiveDanmaku = Pref.enableShowLiveDanmaku.obs;
  RxBool get enableShowDanmakuAdaptive =>
      isLive ? enableShowLiveDanmaku : enableShowDanmaku;

  late final bool autoPiP = Pref.autoPiP;
  bool get isPipMode =>
      (Platform.isAndroid && AndroidHelper.isPipMode) ||
      (PlatformUtils.isDesktop && isDesktopPip);
  late bool isDesktopPip = false;
  late nativeapi.Rectangle _lastWindowBounds;
  static nativeapi.Rectangle? _lastPipBounds;

  nativeapi.Rectangle _adjustPipBounds(
    nativeapi.Rectangle lastRect,
    nativeapi.Size size,
    double aspectRatio,
  ) {
    final lastSize = lastRect.size;
    final lastOrientation = lastSize.orientation;
    final orientation = size.orientation;

    if (lastOrientation != orientation) {
      final double width, height;
      switch (orientation) {
        case .portrait:
          if (lastSize.width > size.height) {
            height = min(lastSize.width, _lastWindowBounds.size.height);
            width = height * aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
        case .landscape:
          if (lastSize.height > size.width) {
            width = lastSize.height;
            height = width / aspectRatio;
          } else {
            height = size.height;
            width = size.width;
          }
      }

      return _lastPipBounds = nativeapi.Rectangle(
        x: lastRect.x,
        y: lastRect.y,
        width: width,
        height: height,
      );
    }
    return _lastPipBounds = nativeapi.Rectangle(
      x: lastRect.x,
      y: lastRect.y,
      width: lastSize.width,
      height: lastSize.width / aspectRatio,
    );
  }

  bool updatePipBounds(Window window) {
    if (isDesktopPip) {
      _lastPipBounds = window.bounds;
      return true;
    }
    return false;
  }

  late final showWindowTitleBar = Pref.showWindowTitleBar;
  late final RxBool isAlwaysOnTop = false.obs;
  void setAlwaysOnTop(bool value, {Window? window}) {
    window ??= WindowController.instance.window;
    if (window == null) return;

    isAlwaysOnTop.value = value;
    window.isAlwaysOnTop = value;
  }

  void exitDesktopPip() {
    final window = WindowController.instance.window;
    if (window == null) return;

    isDesktopPip = false;
    isFullScreen.value = false;
    if (showWindowTitleBar) window.titleBarStyle = .normal;
    window
      ..aspectRatio = 0
      ..minimumSize = DeviceUtils.desktopMinSize
      ..bounds = _lastWindowBounds;
    setAlwaysOnTop(false, window: window);
  }

  void enterDesktopPip() {
    if (!hasMpvPlayer || !capabilities.supportsDesktopPip) return;
    final window = WindowController.instance.window;
    if (window == null) return;

    if (isFullScreen.value) return;

    isDesktopPip = true;
    isFullScreen.value = true;

    _lastWindowBounds = window.bounds;

    if (showWindowTitleBar) window.titleBarStyle = .hidden;

    const shortSide = 280.0;
    const minShortSide = 160.0;
    final nativeapi.Size size;
    final nativeapi.Size minimumSize;
    final state = _videoPlayerController!.state;
    int width = state.width;
    int height = state.height;
    if (width == 0) width = this.width ?? 16;
    if (height == 0) height = this.height ?? 9;
    final aspectRatio = width / height;
    if (height > width) {
      size = nativeapi.Size(width: shortSide, height: shortSide / aspectRatio);
      minimumSize = nativeapi.Size(
        width: minShortSide,
        height: minShortSide / aspectRatio,
      );
    } else {
      size = nativeapi.Size(width: shortSide * aspectRatio, height: shortSide);
      minimumSize = nativeapi.Size(
        width: minShortSide * aspectRatio,
        height: minShortSide,
      );
    }

    window.minimumSize = minimumSize;
    setAlwaysOnTop(true, window: window);
    if (_lastPipBounds != null) {
      window.bounds = _adjustPipBounds(_lastPipBounds!, size, aspectRatio);
    } else {
      window.contentSize = size;
    }
    window.aspectRatio = aspectRatio;
  }

  void toggleDesktopPip() {
    if (isDesktopPip) {
      exitDesktopPip();
    } else {
      enterDesktopPip();
    }
  }

  late bool _isAutoEnterPip = false;
  bool get isAutoEnterPip => _isAutoEnterPip;

  static bool get _isCurrVideoPage {
    final routing = Get.routing;
    if (routing.route is! GetPageRoute) {
      return false;
    }
    return _isVideoPage(routing.current);
  }

  static bool _isVideoPage(String routeName) {
    return routeName == '/videoV' || routeName == '/liveRoom';
  }

  void enterPip({bool autoEnter = false}) {
    if (!hasMpvPlayer || !capabilities.supportsPip) return;
    if (_videoPlayerController case NativePlayer(:final state)) {
      if (Platform.isIOS) {
        if (videoController?.id.value case final textureId?) {
          IOSPipHelper.enter(
            textureId,
            width: state.width == 0 ? width : state.width,
            height: state.height == 0 ? height : state.height,
            autoEnter: autoEnter,
            state: _iosPipState(state),
          );
        }
        return;
      }
      PageUtils.enterPip(
        autoEnter: autoEnter,
        width: state.width == 0 ? width : state.width,
        height: state.height == 0 ? height : state.height,
        isLive: isLive,
        isPlaying: playerStatus.isPlaying,
      );
    }
  }

  void _disableAutoEnterPip() {
    if (_isAutoEnterPip) {
      if (Platform.isIOS) {
        IOSPipHelper.disableAutoEnter();
      } else {
        PiliAndroidHelper.disableAutoEnterPip();
      }
    }
  }

  Map<String, Object> _iosPipState(PlayerState state, [Duration? position]) {
    return {
      'isPlaying': playerStatus.isPlaying,
      'isBuffering': isBuffering.value,
      'isLive': isLive,
      'position': (position ?? state.position).inMilliseconds,
      'duration': durationInMilliseconds,
      'speed': state.rate,
    };
  }

  void _updateIOSPip([Duration? position]) {
    if (Platform.isIOS && IOSPipHelper.needsUpdate) {
      if (_videoPlayerController case final player?) {
        IOSPipHelper.update(_iosPipState(player.state, position));
      }
    }
  }

  // 弹幕相关配置
  late final enableTapDm = PlatformUtils.isMobile && Pref.enableTapDm;
  late final enableTwoFingerDoubleTapDm =
      PlatformUtils.isMobile && Pref.enableTwoFingerDoubleTapDm;
  late RuleFilter filters = Pref.danmakuFilterRule;
  // 关联弹幕控制器
  DanmakuController<DanmakuExtra>? danmakuController;
  bool showDanmaku = true;
  Set<int> dmState = <int>{};
  late final mergeDanmaku = Pref.mergeDanmaku;
  late final String midHash = getCrc32(
    ascii.encode(Accounts.main.mid.toString()),
    0,
  ).toRadixString(16);
  late final RxDouble danmakuOpacity = Pref.danmakuOpacity.obs;

  late List<double> speedList = Pref.speedList;
  late bool enableAutoLongPressSpeed = Pref.enableAutoLongPressSpeed;
  late final showControlDuration = Pref.enableLongShowControl
      ? const Duration(seconds: 30)
      : const Duration(seconds: 3);
  // 字幕
  late double subtitleFontScale = Pref.subtitleFontScale;
  late double subtitleFontScaleFS = Pref.subtitleFontScaleFS;
  late int subtitlePaddingH = Pref.subtitlePaddingH;
  int? tmpSubtitlePaddingB;
  late int subtitlePaddingB = Pref.subtitlePaddingB;
  late double subtitleBgOpacity = Pref.subtitleBgOpacity;
  final bool showVipDanmaku = Pref.showVipDanmaku; // loop unswitching
  late double subtitleStrokeWidth = Pref.subtitleStrokeWidth;
  late int subtitleFontWeight = Pref.subtitleFontWeight;

  // settings
  late final showFSActionItem = Pref.showFSActionItem;
  late final enableShrinkVideoSize = Pref.enableShrinkVideoSize;
  late final darkVideoPage = Pref.darkVideoPage;
  late final enableSlideVolumeBrightness = Pref.enableSlideVolumeBrightness;
  late final enableSlideFS = Pref.enableSlideFS;
  late final enableScrollVolume = Pref.enableScrollVolume;
  late final enableDragSubtitle = Pref.enableDragSubtitle;
  late final fastForBackwardInSeconds = Pref.fastForBackwardDuration;
  late final fastForBackwardDuration = Duration(
    seconds: fastForBackwardInSeconds,
  );

  late final horizontalSeasonPanel = Pref.horizontalSeasonPanel;
  late final preInitPlayer = Pref.preInitPlayer;
  late final showRelatedVideo = Pref.showRelatedVideo;
  late final showVideoReply = Pref.showVideoReply;
  late final showBangumiReply = Pref.showBangumiReply;
  late final reverseFromFirst = Pref.reverseFromFirst;
  late final horizontalPreview = Pref.horizontalPreview;
  late final showDmChart = Pref.showDmChart;
  late final showViewPoints = Pref.showViewPoints;
  late final showFsScreenshotBtn = Pref.showFsScreenshotBtn;
  late final showFsLockBtn = Pref.showFsLockBtn;
  late final keyboardControl = Pref.keyboardControl;
  late final uiScale = Pref.uiScale;

  late final bool autoEnterFullScreen = Pref.autoEnterFullScreen;
  late final bool autoExitFullscreen = Pref.autoExitFullscreen;
  late final bool autoPlayEnable = Pref.autoPlayEnable;
  late final bool enableVerticalExpand = Pref.enableVerticalExpand;
  late final bool pipNoDanmaku = Pref.pipNoDanmaku;

  late final bool tempPlayerConf = Pref.tempPlayerConf;

  late int? cacheVideoQa = PlatformUtils.isMobile || Platform.isLinux
      ? null
      : Pref.defaultVideoQa;
  late int cacheAudioQa = Pref.defaultAudioQa;
  bool enableHeart = true;
  late final String? hwdec = Pref.enableHA ? Pref.hardwareDecoding : null;

  late final progressType = Pref.btmProgressBehavior;
  late final enableQuickDouble = Pref.enableQuickDouble;
  late final fullScreenGestureReverse = Pref.fullScreenGestureReverse;

  late final isRelative = Pref.useRelativeSlide;
  late final offset = isRelative
      ? Pref.sliderDuration / 100
      : Pref.sliderDuration * 1000;

  num get sliderScale => isRelative ? durationInMilliseconds * offset : offset;

  // 播放顺序相关
  late PlayRepeat playRepeat = Pref.playRepeat;

  TextStyle get subTitleStyle => TextStyle(
    height: 1.5,
    fontSize:
        16 * (isFullScreen.value ? subtitleFontScaleFS : subtitleFontScale),
    letterSpacing: 0.1,
    wordSpacing: 0.1,
    color: Colors.white,
    fontWeight: FontWeight.values[subtitleFontWeight],
    backgroundColor: subtitleBgOpacity == 0
        ? null
        : Colors.black.withValues(alpha: subtitleBgOpacity),
  );

  late final Rx<SubtitleViewConfiguration> subtitleConfig = getSubConfig.obs;

  SubtitleViewConfiguration get getSubConfig {
    final subTitleStyle = this.subTitleStyle;
    return SubtitleViewConfiguration(
      style: subTitleStyle,
      strokeStyle: subtitleBgOpacity == 0
          ? subTitleStyle.copyWith(
              color: null,
              background: null,
              backgroundColor: null,
              foreground: Paint()
                ..color = Colors.black
                ..style = PaintingStyle.stroke
                ..strokeWidth = subtitleStrokeWidth,
            )
          : null,
      padding: EdgeInsets.only(
        left: subtitlePaddingH.toDouble(),
        right: subtitlePaddingH.toDouble(),
        bottom: subtitlePaddingB.toDouble(),
      ),
      textScaleFactor: 1,
    );
  }

  void updateSubtitleStyle() {
    subtitleConfig.value = getSubConfig;
  }

  void onUpdatePadding(EdgeInsets padding) {
    tmpSubtitlePaddingB = null;
    subtitlePaddingB = padding.bottom.round().clamp(0, 200);
    updateSubtitleStyle();
    putSubtitleSettings();
  }

  static PlPlayerController? get instance => _instance;

  static bool instanceExists() {
    return _instance != null;
  }

  static void setPlayCallBack(
    PlayCallback? playCallBack, {
    PlayOwner? playOwner,
  }) {
    _playCallBack = playCallBack;
    _playOwner = playOwner;
  }

  static void setPlayOwner(PlayOwner? playOwner) {
    _playOwner = playOwner;
  }

  static PlayOwner? _playOwner;
  static PlayOwner? get playOwner => _playOwner;
  static PlayCallback? _playCallBack;

  static Future<void>? playIfExists() {
    return _playCallBack?.call();
  }

  // try to get PlayerStatus
  static PlayerStatus? getPlayerStatusIfExists() {
    return _instance?.playerStatus;
  }

  static Future<void>? pauseIfExists({
    bool notify = true,
    bool isInterrupt = false,
  }) {
    if ((_instance?.playerStatus.isPlaying ?? false) ||
        (_instance?.media3Active.value ?? false) ||
        (_instance?.media3Opening.value ?? false)) {
      return _instance?.pause(notify: notify, isInterrupt: isInterrupt);
    }
    return null;
  }

  static Future<void>? seekToIfExists(Duration position) {
    return _instance?.seekTo(position);
  }

  static double? getVolumeIfExists() {
    return _instance?.volume.value;
  }

  static Future<void>? setVolumeIfExists(
    double volumeNew, {
    bool showIndicator = true,
  }) {
    return _instance?.setVolume(volumeNew, showIndicator: showIndicator);
  }

  Box video = GStorage.video;

  bool visible = true;

  DeviceOrientation? _orientation;
  late final checkIsAutoRotate = Platform.isAndroid && mode != .gravity;
  StreamSubscription<OrientationParams>? _orientationListener;

  void _stopOrientationListener() {
    _orientationListener?.cancel();
    _orientationListener = null;
  }

  void _onOrientationChanged(OrientationParams param) {
    _orientation = param.orientation;
    if (Platform.isIOS && !visible) return;
    if (controlsLock.value) return;
    final orientation = param.orientation;
    final isFullScreen = this.isFullScreen.value;
    if (checkIsAutoRotate &&
        param.isAutoRotate != true &&
        (!isFullScreen ||
            _isVertical ||
            orientation == .portraitUp ||
            orientation == .portraitDown)) {
      return;
    }
    switch (orientation) {
      case .portraitUp:
        if (!horizontalScreen && !_isVertical && isFullScreen) {
          if (!isManualFS) {
            triggerFullScreen(status: false, orientation: orientation);
          }
        } else {
          portraitUpMode();
        }
      case .portraitDown:
        if (!horizontalScreen) return;
        portraitDownMode();
      case .landscapeLeft:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeLeftMode();
        }
      case .landscapeRight:
        if (!horizontalScreen && !isFullScreen) {
          triggerFullScreen(orientation: orientation, isManualFS: false);
        } else {
          landscapeRightMode();
        }
    }
  }

  // 添加一个私有构造函数
  PlPlayerController._() {
    _mpvBackend = MpvPlaybackBackend();
    _mpvEventSub = _mpvBackend.events.listen(_onMpvEvent);
    _media3SessionManager = Media3SessionManager(
      prepareSource: _prepareMedia3Source,
      buildOpenRequest: _buildMedia3OpenRequest,
      onStateChanged: _onMedia3StateChanged,
    );
    _media3Backend = Media3PlaybackBackend(_media3SessionManager);
    _media3EventSub = _media3Backend.events.listen(_onMedia3Event);

    if (PlatformUtils.isMobile && !DeviceUtils.isChromeOS) {
      _orientationListener = NativeDeviceOrientationPlatform.instance
          .onOrientationChanged(
            checkIsAutoRotate: checkIsAutoRotate,
            angleDegrees: Platform.isAndroid ? Pref.angleDegrees : null,
          )
          .listen(_onOrientationChanged);
    }

    if (!Accounts.heartbeat.isLogin || Pref.historyPause) {
      enableHeart = false;
    }

    if (Platform.isAndroid && autoPiP) {
      if (DeviceUtils.sdkInt < 31) {
        final func = Runnable.implement($Runnable(run: _onUserLeaveHint));
        AndroidHelper$ToDart.onUserLeaveHint = func;
        func.release();
      } else {
        _isAutoEnterPip = true;
      }
    } else if (Platform.isIOS && autoPiP && IOSPipHelper.isAvailable) {
      _isAutoEnterPip = true;
    }
  }

  void _onUserLeaveHint() {
    if (playerStatus.isPlaying && _isCurrVideoPage && capabilities.supportsPip) {
      enterPip();
    }
  }

  // 获取实例 传参
  static PlPlayerController getInstance({bool isLive = false}) {
    // 如果实例尚未创建，则创建一个新实例
    return (_instance ??= PlPlayerController._())
      ..isLive = isLive
      .._playerCount += 1;
  }

  bool _processing = false;
  bool _autoplayOnMedia3Handoff = false;
  bool get processing => _processing;

  // offline
  bool get isFileSource => dataSource is FileSource;

  // 初始化资源
  Future<void> setDataSource(
    DataSource dataSource, {
    bool isLive = false,
    bool autoplay = true,
    // 初始化播放位置
    Duration? seekTo,
    // 初始化播放速度
    double speed = 1.0,
    int? width,
    int? height,
    Duration? duration,
    // 方向
    bool? isVertical,
    // 记录历史记录
    int? aid,
    String? bvid,
    int? cid,
    int? epid,
    int? seasonId,
    int? pgcType,
    VideoType? videoType,
    VoidCallback? onInit,
    Volume? volume,
    bool autoFullScreenFlag = false,
    int? rotate,
    String? videoCodecs,
    String title = '',
  }) async {
    try {
      _processing = true;
      _sourceGeneration++;
      final generation = _sourceGeneration;
      if (_media3SessionManager.activeSessionId != null ||
          _media3SessionManager.isOpening ||
          _media3SessionManager.isReady ||
          _media3SessionManager.isClosing) {
        await _media3SessionManager.closeForReplacement();
        controlsLock.value = false;
      }
      if (!_isCurrentSource(generation)) return;
      _initialSeekPosition = seekTo ?? Duration.zero;
      _profile5Mode = Pref.dolbyVisionProfile5Mode;
      final native =
          (isAndroidOverride ?? Platform.isAndroid) &&
          !isLive &&
          !onlyPlayAudio.value &&
          _profile5Mode == DolbyVisionProfile5Mode.media3 &&
          DolbyVisionProfile5Mode.isProfile5Codec(videoCodecs);
      this.isLive = isLive;
      _videoType = videoType ?? VideoType.ugc;
      this.width = width;
      this.height = height;
      this.dataSource = dataSource;
      _mediaTitle = title;
      _autoplayOnMedia3Handoff = autoplay;
      // 初始化数据加载状态
      dataStatus.value = DataStatus.loading;
      // 初始化全屏方向
      _isVertical = isVertical ?? false;
      _aid = aid;
      _bvid = bvid;
      this.cid = cid;
      _epid = epid;
      _seasonId = seasonId;
      _pgcType = pgcType;

      if (showSeekPreview) {
        _clearPreview();
      }
      cancelLongPressTimer();
      _speedBeforeBoost = null;
      longPressStatus.value = false;
      if (!useMedia3.value &&
          _videoPlayerController != null &&
          _videoPlayerController!.state.playing) {
        await pause(notify: false);
        if (!_isCurrentSource(generation)) return;
      }

      if (_playerCount == 0) {
        return;
      }
      if (!native && useMedia3.value) await _videoPlayerController?.stop();
      if (!_isCurrentSource(generation)) return;
      useMedia3.value = native;
      _needsInitialMedia3StatusNotify = false;
      _media3SourceGeneration = generation;
      await _media3SessionManager.resetForSource(
        initialPosition: native ? (seekTo ?? Duration.zero) : Duration.zero,
        initialSpeed: playbackSpeed,
        duration: duration,
        sourceGeneration: generation,
      );
      if (!_isCurrentSource(generation)) return;
      if (native) {
        _heartDuration = 0;
        playerStatus = .paused;
        isBuffering.value = false;
        danmakuController?.clear();
        if (!await _media3SessionManager.prepare()) return;
        if (!_isCurrentSource(generation)) return;
      } else {
        await _createVideoController(dataSource, seekTo, volume, rotate);
        if (!_isCurrentSource(generation)) return;
      }

      if (_playerCount == 0) {
        _removeListeners();
        unawaited(_mpvBackend.detachPlayer(disposePlayer: true));
        _videoPlayerController = null;
        _videoController = null;
        return;
      }

      updateDuration(
        duration ??
            (useMedia3.value
                ? Duration.zero
                : _videoPlayerController?.state.duration ?? Duration.zero),
      );
      position.value = buffered.value = seekTo?.inSeconds ?? 0;

      dataStatus.value = .loaded;

      if (autoFullScreenFlag && autoEnterFullScreen) {
        triggerFullScreen(status: true);
      }

      await _initializePlayer(autoplay);
      onInit?.call();
    } catch (err, stackTrace) {
      dataStatus.value = DataStatus.error;
      if (kDebugMode) {
        debugPrint(stackTrace.toString());
        debugPrint('plPlayer err:  $err');
      }
    } finally {
      _processing = false;
    }
  }

  String? shadersDirPath;
  Future<String> get copyShadersToExternalDirectory async {
    if (shadersDirPath != null) {
      return shadersDirPath!;
    }

    return shadersDirPath = await AssetUtils.getOrCopy(
      'assets/shaders',
      Assets.mpvAnime4KShaders.followedBy(Assets.mpvAnime4KShadersLite),
      path.join(appSupportDirPath, 'anime_shaders'),
    );
  }

  late final isAnim = _pgcType == 1 || _pgcType == 4;
  late final Rx<SuperResolutionType> superResolutionType =
      (isAnim ? Pref.superResolutionType : SuperResolutionType.disable).obs;
  Future<void> setShader([SuperResolutionType? type, NativePlayer? pp]) async {
    if (!capabilities.supportsShaders) return;
    if (type == null) {
      type = superResolutionType.value;
    } else {
      superResolutionType.value = type;
      if (isAnim && !tempPlayerConf) {
        setting.put(SettingBoxKey.superResolutionType, type.index);
      }
    }
    pp ??= _videoPlayerController;
    if (pp == null) return;
    switch (type) {
      case SuperResolutionType.disable:
        return pp.command(const ['change-list', 'glsl-shaders', 'clr', '']);
      case SuperResolutionType.efficiency:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShadersLite,
          ),
        ]);
      case SuperResolutionType.quality:
        return pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          PathUtils.buildShadersAbsolutePath(
            await copyShadersToExternalDirectory,
            Assets.mpvAnime4KShaders,
          ),
        ]);
    }
  }

  Future<Player> _initPlayer() async {
    assert(_videoPlayerController == null);
    final opt = {
      'video-sync': Pref.videoSync,
      if (Platform.isAndroid) 'ao': Pref.audioOutput,
    };
    final autosync = Pref.autosync;
    if (autosync != '0') {
      opt['autosync'] = autosync;
    }

    final player = await Player.create(
      configuration: PlayerConfiguration(
        logLevel: kDebugMode ? .warn : .error,
        options: opt,
      ),
    );

    // >100% 的音量走 af 增益+限幅，避免直接放大 mpv volume 导致削波
    await setVolumeCapped(
      player,
      PlatformUtils.isMobile ? Pref.playerVolume / 100 : volume.value,
    );

    assert(_videoController == null);

    final surfaceController = await VideoController.create(
      player,
      configuration: VideoControllerConfiguration(
        vo: Platform.isAndroid ? 'null' : null,
        enableHardwareAcceleration: hwdec != null,
        androidAttachSurfaceAfterVideoParameters: false,
        hwdec: hwdec,
      ),
    );

    if (Platform.isAndroid) {
      _videoController = AndroidVideoOutput(
        player,
        surfaceController,
        hardwareDecoding: hwdec ?? 'no',
        profile5Mode: () =>
            _profile5Mode == DolbyVisionProfile5Mode.media3 &&
                (isLive || onlyPlayAudio.value)
            ? DolbyVisionProfile5Mode.software
            : _profile5Mode,
        onNativePlaybackRequested: _handoffToMedia3,
        onError: (error, stackTrace) {
          dataStatus.value = DataStatus.error;
          Utils.reportError(error, stackTrace);
          SmartDialog.showToast('视频渲染失败，请尝试软解或切换非杜比画质');
        },
      );
      // Avoid sizing the surface using mpv's idle window between media loads.
      player.setProperty('force-window', 'no');
    } else {
      _videoController = surfaceController;
    }

    player.setMediaHeader(userAgent: BrowserUa.pc, referer: HttpString.baseUrl);

    _startListeners(player);

    return player;
  }

  late final buffer = Pref.initBuffer(_playbackSpeed.value);
  late final liveBuffer = Pref.initLiveBuffer();

  // 配置播放器
  Future<void> _createVideoController(
    DataSource dataSource,
    Duration? seekTo,
    Volume? volume,
    int? rotate,
  ) async {
    isBuffering.value = false;
    _heartDuration = 0;
    danmakuController?.clear();

    var player = _videoPlayerController;

    if (player == null) {
      player = await _initPlayer();
      if (_playerCount == 0) {
        _removeListeners();
        player.dispose();
        player = null;
        _videoController = null;
        return;
      }
      _videoPlayerController = player;
      _mpvBackend.attachPlayer(player);
      if (isAnim && superResolutionType.value != .disable) {
        await setShader();
      }
    }

    final Map<String, String> extras = {
      if (dataSource is FileSource)
        'cache': 'no'
      else if (isLive)
        ...liveBuffer
      else
        ...buffer,
      'video-rotate': ?rotate?.toString(),
    };

    if (dataSource is NetworkSource &&
        !isLive &&
        VideoUtils.needsAkamaiBoundedRange(
          dataSource.videoSource,
          dataSource.audioSource,
          onlyAudio: onlyPlayAudio.value,
        )) {
      // Akamai 拒绝开放式 Range 请求，让 FFmpeg 以 4 MiB 有界分段拉流。
      extras['stream-lavf-o'] = 'request_size=4194304';
    }

    String video = dataSource.videoSource;
    if (dataSource.audioSource case final audio? when (audio.isNotEmpty)) {
      if (onlyPlayAudio.value) {
        video = audio;
      } else {
        // dely_open need provide length
        video =
            ('edl://'
            '!no_chapters;'
            // '!delay_open,media_type=video;'
            '%${isFileSource ? utf8.encode(video).length : video.length}%$video;'
            '!new_stream;!no_chapters;'
            // '!delay_open,media_type=audio;'
            '%${isFileSource ? utf8.encode(audio).length : audio.length}%$audio');
      }
      audioFilterExtras(volume, map: extras);
    }

    assert(!isLive || seekTo == null);
    await player.open(
      Media(video, start: seekTo, extras: extras.isEmpty ? null : extras),
      play: false,
    );
  }

  Future<void>? refreshPlayer() {
    if (useMedia3.value) return play();
    if (dataSource is FileSource) {
      return null;
    }
    if (_videoPlayerController case final ctr? when (ctr.current.isNotEmpty)) {
      var media = ctr.current.last;
      if (!isLive) media = media.copyWith(start: ctr.state.position);
      return ctr.open(media, play: true);
    }
    return null;
  }

  // 开始播放
  Future<void> _initializePlayer(bool autoplay) async {
    if (_instance == null) return;
    // 设置倍速
    if (!useMedia3.value && _videoPlayerController != null) {
      final speed = isLive ? 1.0 : playbackSpeed;
      if (_videoPlayerController!.state.rate != speed) {
        await setPlaybackSpeed(speed);
      }
    }
    _initVideoFit();

    // 自动播放
    if (autoplay) {
      play();
    }
  }

  Future<void> _handoffToMedia3() async {
    if (useMedia3.value || _playerCount == 0) return;
    final generation = _sourceGeneration;
    final resume =
        playerStatus.isPlaying || (_processing && _autoplayOnMedia3Handoff);
    final pos = currentPosition > Duration.zero
        ? currentPosition
        : _initialSeekPosition;
    useMedia3.value = true;
    _needsInitialMedia3StatusNotify = false;
    _media3SourceGeneration = generation;
    playerStatus = .paused;
    isBuffering.value = false;
    try {
      await _media3SessionManager.resetForSource(
        initialPosition: pos,
        initialSpeed: playbackSpeed,
        duration: durationInMilliseconds > 0
            ? Duration(milliseconds: durationInMilliseconds)
            : null,
        sourceGeneration: generation,
      );
      if (!_isCurrentSource(generation)) return;
      if (resume) {
        await play();
      } else {
        await _media3SessionManager.prepare();
      }
    } catch (error, stackTrace) {
      if (_isCurrentSource(generation)) {
        _reportMedia3Error(error, stackTrace);
      }
    }
  }

  bool _isCurrentSource(int generation) =>
      generation == _sourceGeneration && _playerCount > 0;

  void _onMedia3StateChanged(Media3SessionState state) {
    media3Opening.value = state == Media3SessionState.opening;
    media3Active.value = state == Media3SessionState.ready;
  }

  Future<bool> _prepareMedia3Source(int media3Generation) {
    final sourceGen = _sourceGeneration;
    if (!_isCurrentSource(sourceGen)) {
      return Future<bool>.value(false);
    }
    return _releaseMpvForMedia3(sourceGen);
  }

  Media3OpenRequest _buildMedia3OpenRequest(Duration position, double speed) {
    final colors = ThemeUtils.theme.colorScheme;
    return Media3OpenRequest(
      video: dataSource.videoSource,
      audio: dataSource.audioSource,
      position: position,
      speed: speed,
      headers: {'User-Agent': BrowserUa.pc, 'Referer': HttpString.baseUrl},
      title: _mediaTitle,
      speeds: speedList,
      seekStep: fastForBackwardDuration,
      controlsTimeout: showControlDuration,
      quickDoubleTap: enableQuickDouble,
      longPressSpeed: enableAutoLongPressSpeed ? 0 : longPressSpeed,
      accentColor:
          (colors.brightness == Brightness.light
                  ? colors.inversePrimary
                  : colors.primary)
              .toARGB32(),
    );
  }

  Future<bool> _releaseMpvForMedia3(int generation) async {
    await _videoPlayerController?.stop();
    if (!_isCurrentSource(generation)) return false;
    // The native session owns audio focus and its screen-on lifecycle.
    await audioSessionHandler?.setActive(false);
    if (!_isCurrentSource(generation)) return false;
    _stopWakeLockTimer();
    WakelockPlus.disable();
    _disableAutoEnterPip();
    dataStatus.value = .loaded;
    _updatePlaybackState();
    return true;
  }

  void _onMpvEvent(PlaybackEvent event) {
    if (event case PlaybackErrorEvent(:final error, :final stackTrace)) {
      Utils.reportError(error, stackTrace);
      if (kDebugMode) {
        debugPrint('mpv backend error: $error');
      }
    }
  }

  void _onMedia3Event(PlaybackEvent event) {
    if (!useMedia3.value ||
        _playerCount == 0 ||
        _media3SourceGeneration != _sourceGeneration ||
        (event.sourceGeneration != null &&
            event.sourceGeneration != _sourceGeneration)) {
      return;
    }
    switch (event) {
      case PlaybackReadyEvent():
        dataStatus.value = .loaded;
        _needsInitialMedia3StatusNotify = true;
      case PlaybackSnapshotEvent(:final snapshot):
        isBuffering.value = snapshot.buffering;
        if (snapshot.duration case final dur? when dur > Duration.zero) {
          updateDuration(dur);
        }
        if (_speedBeforeBoost == null) {
          if (snapshot.speed case final spd?) {
            _playbackSpeed.value = spd;
          }
        }
        final status = snapshot.playing
            ? PlayerStatus.playing
            : PlayerStatus.paused;
        final changed = playerStatus != status;
        final shouldNotify = changed || _needsInitialMedia3StatusNotify;
        _needsInitialMedia3StatusNotify = false;
        playerStatus = status;
        if (!snapshot.playing && _speedBeforeBoost != null) {
          unawaited(_restoreTemporarySpeedBoost());
        }
        if (snapshot.position case final pos?) {
          _updatePosition(pos, heartbeat: true);
        }
        _updatePlaybackState();
        if (shouldNotify) {
          _notifyStatusListeners(status);
        }
      case PlaybackSeekEvent(:final position):
        _heartDuration = position.inSeconds;
        _updatePosition(position, heartbeat: false);
        _updatePlaybackState(position: position);
      case PlaybackLockEvent(:final locked):
        controlsLock.value = locked;
        if (locked && _speedBeforeBoost != null) {
          unawaited(_restoreTemporarySpeedBoost());
        }
      case PlaybackFullscreenRequestEvent():
        unawaited(triggerFullScreen(status: !isFullScreen.value));
      case PlaybackBackRequestEvent():
        if (isFullScreen.value) {
          unawaited(triggerFullScreen(status: false));
        } else {
          Get.back();
        }
      case PlaybackCompletedEvent():
        break;
      case PlaybackClosedEvent(:final reason, :final snapshot, :final error):
        _needsInitialMedia3StatusNotify = false;
        controlsLock.value = false;
        isBuffering.value = false;
        if (snapshot.duration case final dur? when dur > Duration.zero) {
          updateDuration(dur);
        }
        if (_speedBeforeBoost != null) {
          _playbackSpeed.value = _speedBeforeBoost!;
          _speedBeforeBoost = null;
        } else if (snapshot.speed case final spd?) {
          _playbackSpeed.value = spd;
        }
        longPressStatus.value = false;
        if (snapshot.position case final pos?) {
          _updatePosition(pos, heartbeat: false);
        }
        final completed = reason == PlaybackCloseReason.completed;
        playerStatus = completed ? .completed : .paused;
        makeHeartBeat(
          completed ? -1 : position.value,
          type: completed ? .completed : .status,
          isManual: true,
        );
        _updatePlaybackState();
        if (reason == PlaybackCloseReason.failed) {
          _reportMedia3Error(
            error ?? 'Media3 playback failed',
            StackTrace.current,
          );
        }
        final eventGeneration = event.sourceGeneration ?? _sourceGeneration;
        final closedStatus = playerStatus;
        Timer.run(() {
          if (!_isCurrentSource(eventGeneration) || !useMedia3.value) return;
          _notifyStatusListeners(closedStatus);
        });
      case PlaybackErrorEvent(:final error, :final stackTrace, :final fatal):
        if (fatal) {
          _reportMedia3Error(error, stackTrace ?? StackTrace.current);
        } else {
          Utils.reportError(error, stackTrace);
        }
    }
  }

  void _reportMedia3Error(Object error, StackTrace stackTrace) {
    playerStatus = .paused;
    isBuffering.value = false;
    dataStatus.value = .error;
    _updatePlaybackState();
    Utils.reportError(error, stackTrace);
    SmartDialog.showToast(
      'Media3 播放失败：$error。请在音视频设置中切回软解，并重新打开视频',
      displayTime: const Duration(seconds: 6),
    );
  }

  List<StreamSubscription>? _subscriptions;
  final Set<ValueChanged<Duration>> _positionListeners = {};
  final Set<ValueChanged<PlayerStatus>> _statusListeners = {};

  void _notifyStatusListeners(PlayerStatus status) {
    for (final listener in _statusListeners.toList()) {
      listener(status);
    }
  }

  void _updatePosition(
    Duration value, {
    bool heartbeat = true,
    bool syncPlaybackStateAtStart = false,
  }) {
    if (value > Duration.zero && dataStatus.value != .loading) {
      _initialSeekPosition = Duration.zero;
    }
    final seconds = value.inSeconds;
    if (position.value != seconds) {
      if (syncPlaybackStateAtStart && seconds == 0 && playerStatus.isPlaying) {
        _updatePlaybackState(position: value);
      }
      position.value = seconds;
      if (heartbeat) makeHeartBeat(seconds);
    }
    for (final listener in _positionListeners.toList()) {
      listener(value);
    }
  }

  Timer? _wakeLockTimer;

  void _startWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = Timer(
      const Duration(milliseconds: 500),
      _stopWakeLock,
    );
  }

  void _stopWakeLockTimer() {
    _wakeLockTimer?.cancel();
    _wakeLockTimer = null;
  }

  void _stopWakeLock() {
    WakelockPlus.disable();
    _updatePlaybackState(debugLabel: 'onVideoPaused');
  }

  void _updatePlaybackState({Duration? position, String? debugLabel}) {
    videoPlayerServiceHandler?.onUpdateState(
      playerStatus,
      isBuffering.value,
      isLive,
      position: position ?? currentPosition,
      speed: playbackSpeed,
      debugLabel: debugLabel,
    );
    _updateIOSPip(position);
  }

  /// 播放事件监听
  void _startListeners(NativePlayer player) {
    assert(_subscriptions == null);
    final stream = player.stream;
    _subscriptions = [
      /// playing
      stream.playing.listen((bool playing) {
        if (useMedia3.value) return;
        if (playing) {
          playerStatus = .playing;
          _stopWakeLockTimer();
          _updatePlaybackState();
          WakelockPlus.enable();

          if (_isAutoEnterPip) {
            if (_isCurrVideoPage) {
              enterPip(autoEnter: true);
            } else {
              _disableAutoEnterPip();
            }
          }
        } else {
          playerStatus = .paused;
          if (_speedBeforeBoost != null) {
            unawaited(_restoreTemporarySpeedBoost());
          }
          _startWakeLockTimer();
          _disableAutoEnterPip();
          _updateIOSPip();
        }

        _notifyStatusListeners(playerStatus);

        final seconds = player.state.position.inSeconds;
        if (seconds != 0) {
          makeHeartBeat(seconds, type: .status);
        }
      }),

      ///completed
      stream.completed.listen((bool completed) {
        if (useMedia3.value) return;
        if (completed) {
          playerStatus = .completed;
          if (_speedBeforeBoost != null) {
            unawaited(_restoreTemporarySpeedBoost());
          }
          _startWakeLockTimer();

          _notifyStatusListeners(.completed);

          makeHeartBeat(-1, type: .completed);
        }
      }),

      /// position
      stream.position.listen((Duration position) {
        if (useMedia3.value) return;
        _updatePosition(position, syncPlaybackStateAtStart: true);
      }),
      stream.duration.listen((Duration duration) {
        if (useMedia3.value) return;
        updateDuration(duration);
        _updateIOSPip();
      }),
      stream.buffer.listen((Duration buffer) {
        if (useMedia3.value) return;
        buffered.value = buffer.inSeconds;
      }),
      stream.buffering.listen((bool buffering) {
        if (useMedia3.value) return;
        isBuffering.value = buffering;
        if (!playerStatus.isCompleted) {
          _stopWakeLockTimer();
          _updatePlaybackState();
        }
      }),
      if (kDebugMode)
        stream.log.listen(((PlayerLog log) {
          if (log.level == 'error' || log.level == 'fatal') {
            Utils.reportError(
              '${log.level}: ${log.prefix}: ${log.text}\n${player.state.playlist}',
              null,
            );
          } else {
            debugPrint(log.toString());
          }
        })),
      stream.error.listen((String event) {
        if (useMedia3.value) return;
        if (dataSource is FileSource &&
            event.startsWith("Failed to open file")) {
          return;
        }
        if (isLive) {
          if (event.startsWith('tcp: ffurl_read returned ') ||
              event.startsWith("Failed to open https://") ||
              event.startsWith("Can not open external file https://")) {
            Timer(const Duration(milliseconds: 3000), refreshPlayer);
          }
          return;
        }
        if (event.startsWith("Failed to open https://") ||
            event.startsWith("Can not open external file https://") ||
            //tcp: ffurl_read returned 0xdfb9b0bb
            //tcp: ffurl_read returned 0xffffff99
            event.startsWith('tcp: ffurl_read returned ')) {
          EasyThrottle.throttle(
            'controllerStream.error.listen',
            const Duration(milliseconds: 10000),
            () => Timer(const Duration(milliseconds: 3000), () {
              // if (kDebugMode) {
              //   debugPrint("isBuffering.value: ${isBuffering.value}");
              // }
              // if (kDebugMode) {
              //   debugPrint("_buffered.value: ${_buffered.value}");
              // }
              if (isBuffering.value && buffered.value == 0) {
                SmartDialog.showToast(
                  '视频链接打开失败，重试中',
                  displayTime: const Duration(milliseconds: 500),
                );
                refreshPlayer();
              }
            }),
          );
        } else if (event.startsWith('Could not open codec')) {
          SmartDialog.showToast('无法加载解码器, $event，可能会切换至软解');
        } else if (!onlyPlayAudio.value) {
          if (event.startsWith("error running") ||
              event.startsWith("Failed to open .") ||
              event.startsWith("Cannot open") ||
              event.startsWith("Can not open")) {
            return;
          }
          if (!kDebugMode) {
            Utils.reportError('$event\n${player.state.playlist}');
          }
          // SmartDialog.showToast('视频加载错误, $event');
        }
      }),
    ];
  }

  /// 移除事件监听
  void _removeListeners() {
    _subscriptions?.forEach((e) => e.cancel());
    _subscriptions?.clear();
    _subscriptions = null;
  }

  /// 跳转至指定位置
  Future<void> seekTo(Duration position) async {
    await _seekToWithResult(position);
  }

  Future<bool> _seekToWithResult(Duration position) async {
    if (_playerCount == 0) return false;
    if (position < Duration.zero) {
      position = Duration.zero;
    }

    final previousHeartDuration = _heartDuration;

    if (useMedia3.value) {
      final generation = _sourceGeneration;
      _heartDuration = position.inSeconds;
      final result = await _media3Backend.seek(position);
      if (!_isCurrentSource(generation)) return false;
      if (!result.isExecuted) {
        _heartDuration = previousHeartDuration;
        return false;
      }
      _initialSeekPosition = position;
      _updatePosition(position, heartbeat: false);
      return true;
    }

    final generation = _sourceGeneration;
    _heartDuration = position.inSeconds;
    danmakuController?.clear();
    final result = await _mpvBackend.seek(position);
    if (!_isCurrentSource(generation)) return false;
    if (!result.isExecuted) {
      _heartDuration = previousHeartDuration;
      return false;
    }
    _initialSeekPosition = position;
    _updateIOSPip(position);
    return true;
  }

  void _updateDanmakuSpeed(double speed) {
    if (danmakuController != null) {
      try {
        danmakuController?.updateOption(
          danmakuController!.option.copyWith(
            duration: DanmakuOptions.danmakuDuration / speed,
            staticDuration: DanmakuOptions.danmakuStaticDuration / speed,
          ),
        );
      } catch (_) {}
    }
  }

  Future<void> _restoreTemporarySpeedBoost({bool syncBackend = true}) async {
    final restoreSpeed = _speedBeforeBoost;
    if (!longPressStatus.value && restoreSpeed == null) {
      return;
    }
    _speedBeforeBoost = null;
    longPressStatus.value = false;
    if (!syncBackend || restoreSpeed == null || _playerCount == 0) {
      return;
    }
    final generation = _sourceGeneration;
    if (useMedia3.value) {
      await _media3Backend.setSpeed(restoreSpeed);
      if (!_isCurrentSource(generation)) return;
      _updatePlaybackState();
      return;
    }
    final result = await _mpvBackend.setSpeed(restoreSpeed);
    if (!_isCurrentSource(generation) || !result.isExecuted) return;
    _updatePlaybackState();
    _updateDanmakuSpeed(restoreSpeed);
  }

  /// 设置倍速
  Future<void> setPlaybackSpeed(double speed) async {
    final previousSpeed = playbackSpeed;
    final generation = _sourceGeneration;
    if (useMedia3.value) {
      final result = await _media3Backend.setSpeed(speed);
      if (!_isCurrentSource(generation) || !result.isExecuted) return;
      _speedBeforeBoost = null;
      longPressStatus.value = false;
      lastPlaybackSpeed = previousSpeed;
      _playbackSpeed.value = speed;
      _updatePlaybackState();
      return;
    }

    if (speed == _videoPlayerController?.state.rate &&
        _speedBeforeBoost == null) {
      return;
    }

    final result = await _mpvBackend.setSpeed(speed);
    if (!_isCurrentSource(generation) || !result.isExecuted) return;
    _speedBeforeBoost = null;
    longPressStatus.value = false;
    lastPlaybackSpeed = previousSpeed;
    if (!isLive) _playbackSpeed.value = speed;
    _updatePlaybackState();
    _updateDanmakuSpeed(speed);
  }

  /// 播放视频
  Future<void> play({bool repeat = false, bool hideControls = true}) async {
    if (_playerCount == 0) return;
    final generation = _sourceGeneration;
    if (!useMedia3.value && hideControls) {
      // 播放时自动隐藏控制条
      controls = false;
    }
    if (repeat || (useMedia3.value && isCompleted)) {
      await seekTo(Duration.zero);
      if (!_isCurrentSource(generation)) return;
    }
    if (useMedia3.value) {
      final startedOpening =
          !_media3Backend.isReady && !_media3SessionManager.isOpening;
      if (startedOpening) {
        playerStatus = .playing;
        isBuffering.value = true;
      }
      final result = await _media3Backend.play();
      if (!_isCurrentSource(generation)) return;
      if (result.isExecuted) {
        playerStatus = _media3Backend.snapshot.playing ? .playing : .paused;
      } else if (result.isRejectedForeground) {
        final notifyPaused = playerStatus.isPlaying;
        playerStatus = .paused;
        isBuffering.value = false;
        _updatePlaybackState();
        if (notifyPaused) {
          _notifyStatusListeners(.paused);
        }
      } else if (playerStatus.isPlaying && !_media3Backend.snapshot.playing) {
        playerStatus = .paused;
        isBuffering.value = false;
      }
      return;
    }

    final result = await _mpvBackend.play();
    if (!_isCurrentSource(generation) || !result.isExecuted) return;

    audioSessionHandler?.setActive(true);

    playerStatus = .playing;
  }

  /// 暂停播放
  Future<void> pause({bool notify = true, bool isInterrupt = false}) async {
    if (_playerCount == 0) return;
    final generation = _sourceGeneration;
    await _restoreTemporarySpeedBoost();
    if (!_isCurrentSource(generation)) return;
    if (useMedia3.value) {
      final result = await _media3Backend.pause();
      if (!_isCurrentSource(generation) || !result.isExecuted) return;
      playerStatus = .paused;
      _updatePlaybackState();
      return;
    }
    final result = await _mpvBackend.pause();
    if (!_isCurrentSource(generation) || !result.isExecuted) return;
    playerStatus = .paused;

    // 主动暂停时让出音频焦点
    if (!isInterrupt) {
      audioSessionHandler?.setActive(false);
    }
  }

  bool tripling = false;

  /// 隐藏控制条
  void hideTaskControls() {
    _timer?.cancel();
    _timer = Timer(showControlDuration, () {
      if (!isSeeking.value && !tripling && hoverDx == null) {
        controls = false;
      }
      _timer = null;
    });
  }

  void onSeekStart(int seekFrom) {
    seekPosition.value = seekFrom;
    isSeeking.value = true;
  }

  void onSeekEnd() {
    hidePreviewIfNeeded();
    hasToasted = false;
    isSeeking.value = false;
    hideTaskControls();
  }

  final RxBool volumeIndicator = false.obs;
  Timer? volumeTimer;
  bool volumeInterceptEventStream = false;

  final double maxVolume = PlatformUtils.isDesktop ? Pref.maxVolume : 1.0;
  Future<void> setVolume(double volume, {bool showIndicator = true}) async {
    if (this.volume.value != volume) {
      this.volume.value = volume;
      try {
        if (PlatformUtils.isDesktop) {
          await setVolumeCapped(
            hasMpvPlayer ? _videoPlayerController : null,
            volume,
          );
        } else {
          FlutterVolumeController.updateShowSystemUI(false);
          await FlutterVolumeController.setVolume(volume);
        }
      } catch (err) {
        if (kDebugMode) debugPrint(err.toString());
      }
    }
    if (showIndicator) {
      volumeIndicator.value = true;
    }
    volumeInterceptEventStream = true;
    volumeTimer?.cancel();
    volumeTimer = Timer(const Duration(milliseconds: 200), () {
      volumeIndicator.value = false;
      volumeInterceptEventStream = false;
      if (PlatformUtils.isDesktop) {
        setting.put(SettingBoxKey.desktopVolume, volume.toPrecision(3));
      }
    });
  }

  /// Toggle Change the videofit accordingly
  void toggleVideoFit(VideoFitType value) {
    _prefFit = videoFit.value = value;
    video.put(VideoBoxKey.cacheVideoFit, value.index);
  }

  /// 读取fit
  var _prefFit = VideoFitType.values[Pref.cacheVideoFit];
  void _initVideoFit() {
    if (_prefFit == .fill && _isVertical) {
      videoFit.value = .contain;
    } else {
      videoFit.value = _prefFit;
    }
  }

  /// 设置后台播放
  void setBackgroundPlay(bool val) {
    videoPlayerServiceHandler?.enableBackgroundPlay = val;
    if (!tempPlayerConf) {
      setting.put(SettingBoxKey.enableBackgroundPlay, val);
    }
  }

  set controls(bool visible) {
    showControls.value = visible;
    _timer?.cancel();
    if (visible) {
      hideTaskControls();
    }
  }

  Timer? longPressTimer;
  void cancelLongPressTimer() {
    longPressTimer?.cancel();
    longPressTimer = null;
  }

  /// 设置长按倍速状态 live模式下禁用
  Future<void> setLongPressStatus(bool val) async {
    if (!val) {
      await _restoreTemporarySpeedBoost();
      return;
    }
    if (isLive ||
        controlsLock.value ||
        longPressStatus.value ||
        !playerStatus.isPlaying) {
      return;
    }
    final baseSpeed = playbackSpeed;
    final boostSpeed = enableAutoLongPressSpeed
        ? baseSpeed * 2
        : longPressSpeed;
    _speedBeforeBoost = baseSpeed;
    lastPlaybackSpeed = baseSpeed;
    longPressStatus.value = true;
    HapticFeedback.lightImpact();

    final generation = _sourceGeneration;
    final result = useMedia3.value
        ? await _media3Backend.setSpeed(boostSpeed)
        : await _mpvBackend.setSpeed(boostSpeed);
    if (!_isCurrentSource(generation)) {
      return;
    }
    if (!result.isExecuted) {
      _speedBeforeBoost = null;
      longPressStatus.value = false;
      return;
    }
    if (!longPressStatus.value) {
      final restoreTarget = playbackSpeed;
      if (useMedia3.value) {
        await _media3Backend.setSpeed(restoreTarget);
      } else {
        final restoreResult = await _mpvBackend.setSpeed(restoreTarget);
        if (_isCurrentSource(generation) && restoreResult.isExecuted) {
          _updateDanmakuSpeed(restoreTarget);
        }
      }
      return;
    }
    if (!useMedia3.value) {
      _updateDanmakuSpeed(boostSpeed);
    }
  }

  bool get isCompleted {
    if (useMedia3.value) {
      return playerStatus.isCompleted ||
          _media3Backend.snapshot.completed ||
          (durationInMilliseconds > 0 &&
              durationInMilliseconds - positionInMilliseconds <= 50);
    }
    // The overlay can rebuild before the native player exists or after disposal.
    final player = _videoPlayerController;
    if (player == null || player.disposed) return false;
    return player.state.completed ||
        (durationInMilliseconds > 0 &&
            durationInMilliseconds - player.state.position.inMilliseconds <=
                50);
  }

  void toggleDanmaku() {
    final newVal = !enableShowDanmakuAdaptive.value;
    enableShowDanmakuAdaptive.value = newVal;
    if (!tempPlayerConf) {
      setting.put(
        isLive
            ? SettingBoxKey.enableShowLiveDanmaku
            : SettingBoxKey.enableShowDanmaku,
        newVal,
      );
    }
  }

  // 双击播放、暂停
  Future<void> onDoubleTapCenter() async {
    if (useMedia3.value) {
      if (!isLive && isCompleted) {
        await play(repeat: true, hideControls: false);
      } else if (playerStatus.isPlaying) {
        await pause();
      } else {
        await play(hideControls: false);
      }
      return;
    }
    final player = _videoPlayerController;
    if (player == null || player.disposed) return;
    if (!isLive && isCompleted) {
      await player.seek(Duration.zero);
      if (_videoPlayerController != player || player.disposed) return;
      await player.play();
    } else if (player.state.playing) {
      await pause();
    } else {
      await play(hideControls: false);
    }
  }

  final RxBool mountSeekBackwardButton = false.obs;
  final RxBool mountSeekForwardButton = false.obs;

  void onDoubleTapSeekBackward() {
    mountSeekBackwardButton.value = true;
  }

  void onDoubleTapSeekForward() {
    mountSeekForwardButton.value = true;
  }

  void onForward(Duration duration) {
    onForwardBackward(currentPosition + duration);
  }

  void onBackward(Duration duration) {
    onForwardBackward(currentPosition - duration);
  }

  void multiBackwardStart([_]) {
    isSeeking.value = true;
    seekPosition.value = max(0, seekPosition.value - fastForBackwardInSeconds);
  }

  void multiBackwardEnd() {
    if (isSeeking.value) {
      isSeeking.value = false;
      onForwardBackward(Duration(seconds: seekPosition.value));
    } else {
      onBackward(fastForBackwardDuration);
    }
  }

  void onForwardBackward(Duration duration) {
    final generation = _sourceGeneration;
    final wasMedia3 = useMedia3.value;
    final target = duration.clamp(
      Duration.zero,
      Duration(milliseconds: durationInMilliseconds),
    );
    unawaited(() async {
      final ok = await _seekToWithResult(target);
      if (!ok ||
          !_isCurrentSource(generation) ||
          useMedia3.value != wasMedia3) {
        return;
      }
      await play();
    }());
  }

  void doubleTapFuc(DoubleTapType type) {
    if (!enableQuickDouble) {
      onDoubleTapCenter();
      return;
    }
    switch (type) {
      case DoubleTapType.left:
        // 双击左边区域 👈
        onDoubleTapSeekBackward();
        break;
      case DoubleTapType.center:
        onDoubleTapCenter();
        break;
      case DoubleTapType.right:
        // 双击右边区域 👈
        onDoubleTapSeekForward();
        break;
    }
  }

  /// 关闭控制栏
  Future<bool> onLockControl(bool val) async {
    feedBack();
    final generation = _sourceGeneration;
    if (val) {
      await _restoreTemporarySpeedBoost();
      if (!_isCurrentSource(generation)) return false;
    }
    if (useMedia3.value) {
      if (_media3Backend.isReady ||
          media3Opening.value ||
          _media3SessionManager.isClosing) {
        try {
          final result = await _media3Backend.setLocked(val);
          if (!_isCurrentSource(generation)) return false;
          if (!result.isExecuted) {
            if (result.isFailed) {
              SmartDialog.showToast(
                '原生播放器锁定状态更新失败：${result.message ?? '未知错误'}',
              );
            }
            return false;
          }
          return true;
        } catch (error, stackTrace) {
          if (!_isCurrentSource(generation)) return false;
          Utils.reportError(error, stackTrace);
          SmartDialog.showToast('原生播放器锁定状态更新失败：$error');
          return false;
        }
      }
      controlsLock.value = val;
      if (!val && showControls.value) {
        showControls.refresh();
      }
      controls = !val;
      return true;
    }
    await _mpvBackend.setLocked(val);
    if (!_isCurrentSource(generation)) return false;
    controlsLock.value = val;
    if (!val && showControls.value) {
      showControls.refresh();
    }
    controls = !val;
    return true;
  }

  void _setFullScreen(bool val) {
    isFullScreen.value = val;
    updateSubtitleStyle();
  }

  double screenRatio = 0.0;
  bool isManualFS = true;
  late final FullScreenMode mode = Pref.fullScreenMode;
  late final horizontalScreen = GlobalData().horizontalScreen;
  late final removeSafeArea = Pref.removeSafeArea;

  Future<void>? changeOrientation({
    required bool isVertical,
    DeviceOrientation? orientation,
  }) {
    if (orientation == null && (mode == .none || mode == .gravity)) {
      return null;
    }
    if (orientation == null &&
        (mode == .vertical ||
            (mode == .auto && isVertical) ||
            (mode == .ratio && (isVertical || screenRatio < kScreenRatio)))) {
      return portraitUpMode();
    } else {
      // https://github.com/flutter/flutter/issues/73651
      // https://github.com/flutter/flutter/issues/183708
      if (Platform.isAndroid) {
        if ((orientation ?? _orientation) == .landscapeRight) {
          return landscapeRightMode();
        } else {
          return landscapeLeftMode();
        }
      } else {
        if (orientation == .landscapeLeft) {
          return landscapeLeftMode();
        } else {
          return landscapeRightMode();
        }
      }
    }
  }

  // 全屏
  bool _fsProcessing = false;
  Future<void> triggerFullScreen({
    bool status = true,
    bool inAppFullScreen = false,
    DeviceOrientation? orientation,
    bool isManualFS = true,
  }) async {
    if (isDesktopPip) return;
    if (isFullScreen.value == status) return;

    if (_fsProcessing) return;
    _fsProcessing = true;
    var transition = false;
    try {
      final needsUnlock =
          controlsLock.value ||
          (useMedia3.value &&
              (_media3SessionManager.hasPendingOrInFlightLock ||
                  _media3SessionManager.isClosing));
      if (!status && needsUnlock) {
        final generation = _sourceGeneration;
        // For Media3, native unlock restores orientation before acknowledging.
        if (!await onLockControl(false) || !_isCurrentSource(generation)) {
          return;
        }
        if (!useMedia3.value) {
          showControls.value = false;
        }
      }
      transition = true;
      this.isManualFS = isManualFS;
      if (status) {
        if (PlatformUtils.isMobile) {
          hideSystemBar();
          await changeOrientation(
            isVertical: isVertical,
            orientation: orientation,
          );
        } else {
          enterDesktopFullScreen(inAppFullScreen: inAppFullScreen);
        }
      } else {
        if (PlatformUtils.isMobile) {
          if (!removeSafeArea) {
            showSystemBar();
          }
          if (orientation == null && mode == .none) {
            return;
          }
          await resetScreenRotation();
        } else {
          exitDesktopFullScreen();
        }
      }
    } finally {
      if (transition) _setFullScreen(status);
      _fsProcessing = false;
    }
  }

  void addPositionListener(ValueChanged<Duration> listener) {
    if (_playerCount == 0) return;
    _positionListeners.add(listener);
  }

  void removePositionListener(ValueChanged<Duration> listener) =>
      _positionListeners.remove(listener);

  void addStatusLister(ValueChanged<PlayerStatus> listener) {
    if (_playerCount == 0) return;
    _statusListeners.add(listener);
  }

  void removeStatusLister(ValueChanged<PlayerStatus> listener) =>
      _statusListeners.remove(listener);

  // 记录播放记录
  Future<void>? makeHeartBeat(
    int progress, {
    HeartBeatType type = .playing,
    bool isManual = false,
    dynamic aid,
    dynamic bvid,
    dynamic cid,
    dynamic epid,
    dynamic seasonId,
    dynamic pgcType,
    VideoType? videoType,
  }) {
    if (isLive ||
        !enableHeart ||
        progress == 0 ||
        (playerStatus.isPaused && !isManual)) {
      return null;
    }

    Future<void> send() {
      return VideoHttp.heartBeat(
        aid: aid ?? _aid,
        bvid: bvid ?? _bvid,
        cid: cid ?? this.cid,
        progress: progress,
        epid: epid ?? _epid,
        seasonId: seasonId ?? _seasonId,
        subType: pgcType ?? _pgcType,
        videoType: videoType ?? _videoType,
      );
    }

    switch (type) {
      case .playing:
        if (progress - _heartDuration >= 5) {
          _heartDuration = progress;
          return send();
        }
      case .status:
        if (progress - _heartDuration >= 2) {
          _heartDuration = progress;
          return send();
        }
      case .completed:
        if (playerStatus.isCompleted &&
            (durationInMilliseconds - positionInMilliseconds) <= 1000) {
          progress = -1;
        }
        return send();
    }
    return null;
  }

  void setPlayRepeat(PlayRepeat type) {
    playRepeat = type;
    if (!tempPlayerConf) video.put(VideoBoxKey.playRepeat, type.index);
  }

  void putSubtitleSettings() {
    setting.putAllNE({
      SettingBoxKey.subtitleFontScale: subtitleFontScale,
      SettingBoxKey.subtitleFontScaleFS: subtitleFontScaleFS,
      SettingBoxKey.subtitlePaddingH: subtitlePaddingH,
      SettingBoxKey.subtitlePaddingB: subtitlePaddingB,
      SettingBoxKey.subtitleBgOpacity: subtitleBgOpacity,
      SettingBoxKey.subtitleStrokeWidth: subtitleStrokeWidth,
      SettingBoxKey.subtitleFontWeight: subtitleFontWeight,
    });
  }

  bool _isCloseAll = false;
  bool get isCloseAll => _isCloseAll;

  Future<void>? resetScreenRotation() {
    if (horizontalScreen) {
      return fullMode();
    } else {
      return portraitUpMode();
    }
  }

  void onCloseAll() {
    _isCloseAll = true;
    if (PlatformUtils.isDesktop) exitDesktopFullScreen();
    dispose();
    Get.until((route) => route.isFirst);
  }

  void dispose() {
    // 每次减1，最后销毁
    resetScreenRotation();
    cancelLongPressTimer();
    if (!_isCloseAll && _playerCount > 1) {
      _playerCount -= 1;
      _heartDuration = 0;
      return;
    }

    _playerCount = 0;
    _sourceGeneration++;
    _speedBeforeBoost = null;
    longPressStatus.value = false;
    _media3EventSub?.cancel();
    _media3EventSub = null;
    _mpvEventSub?.cancel();
    _mpvEventSub = null;
    unawaited(_media3SessionManager.dispose());
    if (removeSafeArea) {
      showSystemBar();
    }
    danmakuController = null;
    _stopOrientationListener();
    _disableAutoEnterPip();
    setPlayCallBack(null);
    dmState.clear();
    if (showSeekPreview) {
      _clearPreview();
    }
    if (Platform.isAndroid) {
      AndroidHelper$ToDart.onUserLeaveHint = null;
    } else if (Platform.isIOS) {
      IOSPipHelper.dispose();
    }
    _timer?.cancel();
    // _position.close();
    // _playerEventSubs?.cancel();
    // _sliderPosition.close();
    // _sliderTempPosition.close();
    // _isSliderMoving.close();
    // _duration.close();
    // _buffered.close();
    // _showControls.close();
    // _controlsLock.close();

    // playerStatus.close();
    // dataStatus.close();

    if (PlatformUtils.isDesktop && isAlwaysOnTop.value) {
      WindowController.instance.window?.isAlwaysOnTop = false;
    }

    _removeListeners();
    unawaited(_mpvBackend.dispose());
    _positionListeners.clear();
    _statusListeners.clear();
    _stopWakeLockTimer();
    WakelockPlus.disable();
    if (kDebugMode) {
      debugPrint('dispose player');
    }
    _videoPlayerController?.dispose();
    _videoPlayerController = null;
    _videoController = null;
    _instance = null;
    videoPlayerServiceHandler?.clear();
  }

  static void updatePlayCount() {
    if (_instance?._playerCount == 1) {
      _instance?.dispose();
    } else {
      _instance?._playerCount -= 1;
    }
  }

  void setContinuePlayInBackground() {
    continuePlayInBackground.toggle();
    if (!tempPlayerConf) {
      setting.put(
        SettingBoxKey.continuePlayInBackground,
        continuePlayInBackground.value,
      );
    }
  }

  late final Map<String, ui.Image?> previewCache = {};
  LoadingState<VideoShotData>? videoShot;
  double? hoverDx;
  late final RxBool showPreview = false.obs;
  late final showSeekPreview = Pref.showSeekPreview;
  late final previewIndex = RxnInt();

  void updatePreviewIndex(int seconds) {
    if (videoShot == null) {
      videoShot = LoadingState.loading();
      getVideoShot();
      return;
    }
    if (videoShot case Success(:final response)) {
      showPreview.value = true;
      final index = max(
        0,
        (response.index.where((item) => item <= seconds).length - 2),
      );
      if (previewIndex.value != index) {
        previewIndex.value = index;
      } else if (hoverDx != null) {
        previewIndex.refresh();
      }
    }
  }

  void hidePreviewIfNeeded() {
    if (showSeekPreview) {
      hidePreview();
    }
  }

  void hidePreview() {
    hoverDx = null;
    showPreview.value = false;
  }

  void _clearPreview() {
    hidePreview();
    previewIndex.value = null;
    videoShot = null;
    for (final i in previewCache.values) {
      i?.dispose();
    }
    previewCache.clear();
  }

  Future<void> getVideoShot() async {
    videoShot = await VideoHttp.videoshot(bvid: bvid, cid: cid!);
  }

  int _screenshotState = 0;
  Future<void> takeScreenshot() async {
    if (!hasMpvPlayer || !capabilities.supportsScreenshot) return;
    if (_screenshotState > 0) return;
    _screenshotState = 1;
    SmartDialog.showToast('截图中');
    final image = await _videoPlayerController?.screenshot();
    if (image != null) {
      SmartDialog.showToast('点击弹窗或按 Enter 保存截图');
      await showDialog(
        context: Get.context!,
        requestFocus: true,
        builder: (context) {
          Future<void> save() async {
            if (_screenshotState > 1) return;
            _screenshotState = 2;
            final bytes = await image.toByteData(format: .png);
            if (bytes != null) {
              final time = DurationUtils.formatDuration(
                positionInMilliseconds / 1000,
              ).replaceAll(':', '-');
              ImageUtils.saveByteImg(
                bytes: bytes.buffer.asUint8List(),
                fileName: 'screenshot_${cid}_$time',
              );
            } else {
              SmartDialog.showToast('保存失败');
            }
            Get.back();
          }

          return Focus(
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent) {
                final key = event.logicalKey;
                if (key == .keyS || key == .enter || key == .numpadEnter) {
                  save();
                  return .handled;
                }
              }
              return .ignored;
            },
            child: GestureDetector(
              onTap: save,
              child: ScreenshotLayout(
                color: ColorScheme.of(context).onInverseSurface,
                child: RawImage(image: image),
              ),
            ),
          );
        },
      );
      image.dispose();
    } else {
      SmartDialog.showToast('截图失败');
    }
    _screenshotState = 0;
  }

  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (didPop) {
      if (playerStatus.isPlaying) {
        pause();
      }

      setPlayCallBack(null);

      if (Platform.isAndroid && _playerCount <= 1) {
        _disableAutoEnterPip();
        if (!setSystemBrightness) {
          ScreenBrightnessPlatform.instance.resetApplicationScreenBrightness();
        }
      }

      return;
    }

    if (controlsLock.value) {
      onLockControl(false);
      return;
    }
    if (isDesktopPip) {
      exitDesktopPip();
      return;
    }
    if (isFullScreen.value) {
      triggerFullScreen(status: false);
      return;
    }
    Get.back();
  }
}
