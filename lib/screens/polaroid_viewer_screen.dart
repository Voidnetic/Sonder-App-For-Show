import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, lerpDouble;

import 'package:flutter/material.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../theme/app_theme.dart';
import '../utils/photo_saver.dart';
import '../utils/time_format.dart';
import '../widgets/instant_camera.dart';
import 'active_moment_screen.dart';

/// An opened capsule's photos as big instant prints, one at a time (the default photo viewer; the
/// story-style slideshow is the other choice in Profile → Photo viewer).
///
/// - [firstReveal] (the first time someone opens the capsule): an instant camera drops in, flashes, and
///   each photo slides out of its slot and develops from the middle out. "Shake" speeds it up.
/// - Otherwise (Past Vault): the photos are already developed, the next one peeks out underneath, and
///   "Play" goes through them by itself.
/// - Drag a photo away (or tap the right side) for the next one, the left side for the one before.
///   Double-tap for ❤️.
/// - Reactions stick to the photo and a typed reply sticks on it like a note; both go to the moment's
///   chat as replies to that photo (with its thumbnail), and earlier replies show up on the photos too.
/// - The grid button shows everyone's photos, filtered by who took them.
class PolaroidViewerScreen extends StatefulWidget {
  final Moment moment;
  final List<Memory> memories;
  final int initialIndex;
  final bool firstReveal;

  /// Shown as "⋯" in the corner (hide, report or block).
  final Future<void> Function(Memory memory)? onOptions;

  static const reactions = ['❤️', '😂', '🔥', '😮'];
  static const developTime = Duration(milliseconds: 6500);
  static const playInterval = Duration(milliseconds: 2800);

  const PolaroidViewerScreen({
    super.key,
    required this.moment,
    required this.memories,
    this.initialIndex = 0,
    this.firstReveal = false,
    this.onOptions,
  });

  @override
  State<PolaroidViewerScreen> createState() => _PolaroidViewerScreenState();
}

/// A reply stuck on a photo: what it says and who wrote it when ("ALI · 3 H AGO").
typedef _Note = ({String text, String byline});

class _PolaroidViewerScreenState extends State<PolaroidViewerScreen> with TickerProviderStateMixin {
  static const _swipeOut = 80.0; // drag further than this (or fling) for the next photo
  static const _tilts = [-1.2, 0.9, -0.5, 1.4, -0.9, 0.4]; // degrees, so the prints look hand-placed

  late int _index = widget.initialIndex;

  // The camera dropping in (0 = hidden above, 1 = in place), its little jump, and the flash.
  late final _cam = AnimationController(vsync: this, duration: const Duration(milliseconds: 550));
  late final _kick = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
  late final _flash = AnimationController(vsync: this, duration: const Duration(milliseconds: 400));
  // The photo sliding out of the camera, then developing.
  late final _eject = AnimationController(vsync: this, duration: const Duration(milliseconds: 1250), value: 1);
  late final _develop = AnimationController(vsync: this, duration: PolaroidViewerScreen.developTime, value: 1)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _developed.add(_current.id);
    });
  // Dragging and throwing the photo, the next one rising into place, the shake, the ❤️ and a new note.
  late final _swipe = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  late final _rise = AnimationController(vsync: this, duration: const Duration(milliseconds: 420), value: 1);
  late final _wiggle = AnimationController(vsync: this, duration: const Duration(milliseconds: 640));
  late final _heart = AnimationController(vsync: this, duration: const Duration(milliseconds: 800));
  late final _notePop = AnimationController(vsync: this, duration: const Duration(milliseconds: 450), value: 1);

  double _dx = 0;
  double _swipeFrom = 0, _swipeTo = 0;

  /// Photos that have finished developing, and how far the others got before you moved on.
  final _developed = <String>{};
  final _partial = <String, double>{};

  final _stickers = <String, List<String>>{};
  final _notes = <String, _Note>{};

  final _reply = TextEditingController();
  final _replyFocus = FocusNode();
  bool _busy = false;
  Timer? _play;
  final _timers = <Timer>[];
  ({String text, bool view})? _toast;
  Timer? _toastTimer;
  Timer? _pendingTap; // a single tap waits a moment in case a second one makes it a double-tap
  DateTime? _lastTap;
  bool _hint = false;
  bool _hintShown = false;

  Memory get _current => widget.memories[_index];
  bool get _hasNext => _index < widget.memories.length - 1;
  bool get _isDeveloped => _developed.contains(_current.id);

  @override
  void initState() {
    super.initState();
    if (!widget.firstReveal) _developed.addAll(widget.memories.map((m) => m.id));
    _swipe.addListener(() {
      setState(() => _dx = lerpDouble(_swipeFrom, _swipeTo, Curves.easeOut.transform(_swipe.value))!);
    });
    _loadReplies();
    WidgetsBinding.instance.addPostFrameCallback((_) => _present());
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _play?.cancel();
    _toastTimer?.cancel();
    _pendingTap?.cancel();
    for (final c in [_cam, _kick, _flash, _eject, _develop, _swipe, _rise, _wiggle, _heart, _notePop]) {
      c.dispose();
    }
    _reply.dispose();
    _replyFocus.dispose();
    super.dispose();
  }

  void _later(int ms, VoidCallback action) {
    _timers.add(
      Timer(Duration(milliseconds: ms), () {
        if (mounted) action();
      }),
    );
  }

  /// Earlier replies to these photos (from the chat): emoji become stickers, the newest comment a note.
  Future<void> _loadReplies() async {
    final List<ChatMessage> messages;
    try {
      messages = await SonderApi.instance.getMessages(widget.moment.id);
    } catch (_) {
      return; // the photos work without them
    }
    if (!mounted) return;
    final myId = SonderApi.instance.currentUser.value?.id;
    setState(() {
      for (final msg in messages) {
        final id = msg.memoryId;
        if (id == null || msg.isSystem) continue;
        if (_isEmoji(msg.text)) {
          final list = _stickers.putIfAbsent(id, () => []);
          if (!list.contains(msg.text)) list.add(msg.text);
        } else {
          final who = msg.author == null || msg.author!.id == myId ? 'YOU' : msg.author!.name.toUpperCase();
          _notes[id] = (text: msg.text, byline: '$who · ${timeAgo(msg.createdAt).toUpperCase()}');
        }
      }
    });
  }

  static bool _isEmoji(String text) => text.characters.length <= 2 && !RegExp(r'[A-Za-z0-9]').hasMatch(text);

  // ------------------------------------------------------------------ moving between photos

  /// Shows the current photo: out of the camera the first time, as it was if you've seen it.
  void _present() {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    final memory = _current;
    if (_developed.contains(memory.id)) {
      _develop.value = 1;
      _eject.value = 1;
      _cam.reverse();
      return;
    }
    final partial = _partial.remove(memory.id);
    if (partial != null) {
      // Seen before, still developing: carries on from where it was.
      _eject.value = 1;
      _cam.reverse();
      _develop.value = partial;
      _develop.forward();
      return;
    }
    _eject.value = 0;
    _develop.value = 0;
    _cam.forward();
    _later(480, () {
      _flash.forward(from: 0);
      _kick.forward(from: 0);
      _eject.forward(from: 0);
      _develop.forward(from: 0);
    });
    _later(1750, () => _cam.reverse());
    if (!_hintShown && widget.memories.length > 1) {
      _hintShown = true;
      _later(2400, () => setState(() => _hint = true));
      _later(5600, () => setState(() => _hint = false));
    }
  }

  void _goTo(int index, {bool rise = true}) {
    if (index == _index) return;
    if (!_developed.contains(_current.id)) _partial[_current.id] = _develop.value;
    _develop.stop();
    setState(() {
      _index = index;
      _dx = 0;
      _hint = false;
    });
    if (rise && (_developed.contains(_current.id) || _partial.containsKey(_current.id))) {
      _rise.forward(from: 0);
    } else {
      _rise.value = 1;
    }
    _present();
  }

  /// Throws the photo off to one side, then shows the next (or previous) one.
  Future<void> _throw(int direction) async {
    final target = _index + direction;
    if (target < 0) {
      _snapBack();
      return;
    }
    if (target >= widget.memories.length) {
      _snapBack();
      _stopPlay();
      await _openGrid();
      return;
    }
    final width = MediaQuery.sizeOf(context).width;
    _swipeFrom = _dx;
    _swipeTo = -direction * width * 1.3;
    await _swipe.forward(from: 0);
    if (!mounted) return;
    _goTo(target);
  }

  void _snapBack() {
    _swipeFrom = _dx;
    _swipeTo = 0;
    _swipe.forward(from: 0);
  }

  void _next() => _throw(1);
  void _previous() => _throw(-1);

  void _onDragEnd(DragEndDetails details) {
    final v = details.primaryVelocity ?? 0;
    if (_dx < -_swipeOut || v < -700) {
      _stopPlay();
      _throw(1);
    } else if (_dx > _swipeOut || v > 700) {
      _stopPlay();
      _throw(-1);
    } else {
      _snapBack();
    }
  }

  /// Tap the right side for the next photo, the left side for the one before; double-tap for ❤️.
  void _onTap(bool leftSide) {
    if (_replyFocus.hasFocus) {
      _replyFocus.unfocus();
      return;
    }
    final now = DateTime.now();
    if (_lastTap != null && now.difference(_lastTap!) < const Duration(milliseconds: 320)) {
      _pendingTap?.cancel();
      _lastTap = null;
      _send('❤️', heart: true);
      return;
    }
    _lastTap = now;
    _pendingTap?.cancel();
    _pendingTap = Timer(const Duration(milliseconds: 320), () {
      if (!mounted) return;
      _stopPlay();
      leftSide ? _previous() : _next();
    });
  }

  void _togglePlay() {
    if (_play != null) {
      _stopPlay();
      return;
    }
    setState(() {
      _play = Timer.periodic(PolaroidViewerScreen.playInterval, (_) {
        if (!mounted) return;
        if (_hasNext) {
          _throw(1);
        } else {
          _stopPlay();
        }
      });
    });
    if (_hasNext) _throw(1);
  }

  void _stopPlay() {
    if (_play == null) return;
    _play!.cancel();
    if (mounted) setState(() => _play = null);
  }

  /// Speeds up developing, with a little wiggle.
  void _shake() {
    _wiggle.forward(from: 0);
    _develop.animateTo(1, duration: const Duration(milliseconds: 700));
  }

  // ------------------------------------------------------------------ replies

  Future<void> _send(String text, {bool heart = false}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _busy) return;
    final memory = _current;
    _stopPlay();
    if (heart) _heart.forward(from: 0);
    setState(() => _busy = true);
    try {
      await SonderApi.instance.sendMessage(widget.moment.id, trimmed, memoryId: memory.id);
      if (!mounted) return;
      setState(() {
        if (_isEmoji(trimmed)) {
          final list = _stickers.putIfAbsent(memory.id, () => []);
          if (!list.contains(trimmed)) list.add(trimmed);
        } else {
          _notes[memory.id] = (text: trimmed, byline: 'YOU · JUST NOW');
          _reply.clear();
          _replyFocus.unfocus();
        }
      });
      if (!_isEmoji(trimmed)) _notePop.forward(from: 0);
      _showToast(_isEmoji(trimmed) ? 'Sent $trimmed to the chat' : 'Posted in the chat with the photo', view: true);
    } catch (e) {
      _showToast(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showToast(String text, {bool view = false}) {
    if (!mounted) return;
    _toastTimer?.cancel();
    setState(() => _toast = (text: text, view: view));
    _toastTimer = Timer(const Duration(milliseconds: 3500), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  void _openChat() {
    _stopPlay();
    setState(() => _toast = null);
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => ActiveMomentScreen(moment: widget.moment, chatOnly: true)),
    );
  }

  Future<void> _saveToGallery() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await PhotoSaver.saveMemory(_current);
      _showToast('Saved to your gallery ✓');
    } catch (e) {
      _showToast(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openOptions() async {
    _stopPlay();
    await widget.onOptions?.call(_current);
  }

  /// Everyone's photos, filtered by who took them. Tapping one shows it big.
  Future<void> _openGrid() async {
    _stopPlay();
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) =>
          _EveryonesPhotos(moment: widget.moment, memories: widget.memories, stickers: _stickers, current: _index),
    );
    if (picked != null && mounted) _goTo(picked);
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final light = !AppTheme.isDark;
    return Scaffold(
      key: const Key('polaroid-viewer'),
      backgroundColor: light ? const Color(0xFFF6EFE2) : AppTheme.kCanvas,
      resizeToAvoidBottomInset: true,
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: light
              ? const RadialGradient(
                  center: Alignment(0, -0.6),
                  radius: 1.2,
                  colors: [Color(0xFFFFFBF2), Color(0xFFF2E9D8)],
                )
              : null,
        ),
        child: Stack(
          children: [
            SafeArea(
              child: Column(
                children: [
                  _topBar(),
                  Expanded(child: LayoutBuilder(builder: (context, box) => _stage(box))),
                  _dots(),
                  const SizedBox(height: 10),
                  _reactionBar(),
                  const SizedBox(height: 12),
                  _replyBar(),
                  const SizedBox(height: 10),
                ],
              ),
            ),
            // The camera's flash.
            IgnorePointer(
              child: AnimatedBuilder(
                animation: _flash,
                builder: (context, _) => _flash.isAnimating
                    ? ColoredBox(
                        color: Colors.white.withValues(alpha: 0.85 * (1 - _flash.value)),
                        child: const SizedBox.expand(),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _circleButton(IconData icon, {required Key key, required String tooltip, VoidCallback? onTap, Widget? child}) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        key: key,
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          margin: const EdgeInsets.only(left: 6),
          decoration: AppTheme.sticker(AppTheme.kSurface, circle: true, border: 2.5, offset: 2),
          child: Center(child: child ?? Icon(icon, size: 21, color: AppTheme.kTextPrimary)),
        ),
      ),
    );
  }

  Widget _topBar() {
    final n = widget.memories.length;
    final where = widget.firstReveal ? 'Developing' : 'Past Vault';
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Row(
        children: [
          _circleButton(
            Icons.close_rounded,
            key: const Key('polaroid-close'),
            tooltip: 'Close',
            onTap: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.moment.title,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: AppTheme.kTextPrimary),
                ),
                Text(
                  '$where · ${_index + 1} of $n',
                  key: const Key('polaroid-counter'),
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: AppTheme.kTextSecondary),
                ),
              ],
            ),
          ),
          _circleButton(
            Icons.grid_view_rounded,
            key: const Key('polaroid-grid'),
            tooltip: "Everyone's photos",
            onTap: _openGrid,
          ),
          _circleButton(
            Icons.download_rounded,
            key: const Key('polaroid-save'),
            tooltip: 'Save to gallery',
            onTap: _saveToGallery,
          ),
          if (widget.onOptions != null)
            _circleButton(
              Icons.more_horiz_rounded,
              key: const Key('polaroid-options'),
              tooltip: 'Options',
              onTap: _openOptions,
            ),
        ],
      ),
    );
  }

  /// The photo (and the next one underneath), the camera above it, and the ❤️.
  Widget _stage(BoxConstraints box) {
    const minTop = 18.0;
    const captionHeight = 58.0;
    final cardWidth = math
        .min(box.maxWidth - 24, math.min(480.0, (box.maxHeight - minTop - 14 - captionHeight - 12) * 3 / 4))
        .clamp(120.0, 480.0);
    final cardHeight = 12 + cardWidth * 4 / 3 + captionHeight;
    final top = math.max(minTop, (box.maxHeight - cardHeight - 8) / 2); // centred in the space there is
    final memories = widget.memories;
    final showUnder =
        _hasNext && (_developed.contains(memories[_index + 1].id) || _partial.containsKey(memories[_index + 1].id));

    Widget card(int i) => _Polaroid(
      key: Key('polaroid-card-${memories[i].id}'),
      memory: memories[i],
      width: cardWidth,
      captionHeight: captionHeight,
      develop: i == _index ? null : (_developed.contains(memories[i].id) ? 1 : _partial[memories[i].id] ?? 0),
      developAnimation: _develop,
      stickers: _stickers[memories[i].id] ?? const [],
      note: _notes[memories[i].id],
      notePop: i == _index ? _notePop : null,
    );

    return ClipRect(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // The next photo, peeking out underneath; it comes up as you drag the top one away.
          if (showUnder)
            Positioned(
              left: (box.maxWidth - cardWidth) / 2,
              top: top,
              child: IgnorePointer(
                child: Builder(
                  builder: (context) {
                    final t = (_dx.abs() / 220).clamp(0.0, 1.0);
                    return Transform.translate(
                      offset: Offset(0, 12 * (1 - t)),
                      child: Transform.rotate(
                        angle: (3 * (1 - t) + _tilts[(_index + 1) % _tilts.length] * t) * math.pi / 180,
                        child: Transform.scale(scale: 0.96 + 0.04 * t, child: card(_index + 1)),
                      ),
                    );
                  },
                ),
              ),
            ),
          // The photo on top.
          Positioned(
            left: (box.maxWidth - cardWidth) / 2,
            top: top,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) => _swipe.stop(),
              onHorizontalDragUpdate: (d) => setState(() => _dx += d.delta.dx),
              onHorizontalDragEnd: _onDragEnd,
              onVerticalDragEnd: (d) {
                if ((d.primaryVelocity ?? 0) > 400) Navigator.of(context).maybePop();
              },
              onTapUp: (d) => _onTap(d.localPosition.dx < cardWidth / 3),
              child: AnimatedBuilder(
                animation: Listenable.merge([_eject, _rise, _wiggle]),
                builder: (context, child) {
                  final e = const Cubic(0.25, 0.9, 0.3, 1).transform(_eject.value);
                  final r = Curves.easeOutBack.transform(_rise.value);
                  final wiggle = math.sin(_wiggle.value * math.pi * 4) * 3 * (1 - _wiggle.value);
                  final tilt = _tilts[_index % _tilts.length] * r + 3 * (1 - r) + wiggle + _dx / 18;
                  return Transform.translate(
                    offset: Offset(_dx, -(cardHeight + top + 40) * (1 - e) + 12 * (1 - r)),
                    child: Transform.rotate(
                      angle: tilt * math.pi / 180,
                      child: Transform.scale(scale: (0.86 + 0.14 * e) * (0.96 + 0.04 * r), child: child),
                    ),
                  );
                },
                child: card(_index),
              ),
            ),
          ),
          // The camera, above the photo coming out of it.
          Positioned(
            left: 0,
            right: 0,
            top: math.max(4.0, top - 14),
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: Listenable.merge([_cam, _kick]),
                builder: (context, child) {
                  final c = const Cubic(0.3, 1.35, 0.5, 1).transform(_cam.value);
                  final k = math.sin(_kick.value * math.pi);
                  if (_cam.value == 0) return const SizedBox.shrink();
                  return Transform.translate(
                    offset: Offset(0, -260 * (1 - c) - 6 * k),
                    child: Transform.scale(scale: 1 + 0.04 * k, child: child),
                  );
                },
                child: const Center(child: InstantCamera(width: 250)),
              ),
            ),
          ),
          // Double-tap ❤️.
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _heart,
                builder: (context, _) {
                  if (!_heart.isAnimating) return const SizedBox.shrink();
                  final v = _heart.value;
                  final scale = v < 0.3 ? v / 0.3 * 1.15 : (v < 0.5 ? 1.15 - (v - 0.3) * 1 : 0.95 + (v - 0.5) * 0.1);
                  return Center(
                    child: Opacity(
                      opacity: v < 0.8 ? 1 : (1 - v) / 0.2,
                      child: Transform.scale(
                        scale: scale,
                        child: const Text('❤️', style: TextStyle(fontSize: 110)),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          if (_toast != null)
            Positioned(left: 12, right: 12, bottom: 4, child: _toastPill(_toast!))
          else if (_hint)
            Positioned(
              left: 0,
              right: 0,
              bottom: 4,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(color: AppTheme.kInk, borderRadius: BorderRadius.circular(99)),
                    child: const Text(
                      'Drag the photo away for the next one 👉',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _dots() {
    final n = widget.memories.length;
    if (n > 14 || n < 2) return const SizedBox(height: 7);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < n; i++)
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            width: i == _index ? 20 : 7,
            height: 7,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: i == _index ? AppTheme.kTextPrimary : AppTheme.kTextSecondary.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ],
    );
  }

  Widget _reactionBar() {
    final developing = !_isDeveloped;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: AppTheme.sticker(AppTheme.kSurface, radius: 99, border: 2.5, offset: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final emoji in PolaroidViewerScreen.reactions)
            GestureDetector(
              key: Key('polaroid-react-$emoji'),
              onTap: () => _send(emoji),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(emoji, style: const TextStyle(fontSize: 25)),
              ),
            ),
          Container(
            width: 2,
            height: 26,
            margin: const EdgeInsets.symmetric(horizontal: 6),
            color: AppTheme.kTextSecondary.withValues(alpha: 0.2),
          ),
          GestureDetector(
            key: Key(developing ? 'polaroid-shake' : 'polaroid-play'),
            onTap: developing ? _shake : _togglePlay,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 6, 8),
              child: Text(
                developing ? '👋 Shake' : (_play != null ? '❚❚ Pause' : '▶ Play'),
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: AppTheme.kTextPrimary),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _replyBar() {
    final mine = _current.author.id == SonderApi.instance.currentUser.value?.id;
    final whose = mine ? 'your' : "${_current.author.name}'s";
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: Container(
              decoration: AppTheme.sticker(AppTheme.kSurface, radius: 26, border: 2.5, offset: 3),
              child: TextField(
                key: const Key('polaroid-reply-field'),
                controller: _reply,
                focusNode: _replyFocus,
                onTap: _stopPlay,
                textInputAction: TextInputAction.send,
                onSubmitted: (text) => _send(text),
                maxLength: 2000,
                style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.kTextPrimary),
                decoration: InputDecoration(
                  counterText: '',
                  hintText: 'Reply to $whose photo…',
                  hintStyle: TextStyle(color: AppTheme.kTextSecondary, fontWeight: FontWeight.w600),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            key: const Key('polaroid-send'),
            onTap: () => _send(_reply.text),
            child: Container(
              width: 50,
              height: 50,
              decoration: AppTheme.sticker(AppTheme.kSunshine, circle: true, border: 2.5, offset: 3),
              child: _busy
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTheme.kInk),
                    )
                  : const Icon(Icons.arrow_upward_rounded, color: AppTheme.kInk),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toastPill(({String text, bool view}) toast) {
    return Center(
      child: Container(
        key: const Key('polaroid-toast'),
        padding: EdgeInsets.fromLTRB(14, toast.view ? 7 : 10, toast.view ? 7 : 14, toast.view ? 7 : 10),
        decoration: BoxDecoration(color: AppTheme.kInk, borderRadius: BorderRadius.circular(14)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                toast.text,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
            if (toast.view) ...[
              const SizedBox(width: 10),
              GestureDetector(
                key: const Key('polaroid-toast-view'),
                onTap: _openChat,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: AppTheme.kSunshine, borderRadius: BorderRadius.circular(9)),
                  child: const Text(
                    'View',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: AppTheme.kInk),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One instant print: the photo (developing, if [develop] < 1), a handwritten caption, who took it, the
/// reactions stuck on it and the newest reply as a sticky note.
class _Polaroid extends StatelessWidget {
  final Memory memory;
  final double width;
  final double captionHeight;

  /// How developed it is (0 to 1), or null to follow [developAnimation] (the photo on top).
  final double? develop;
  final Animation<double> developAnimation;
  final List<String> stickers;
  final _Note? note;
  final Animation<double>? notePop;
  final bool small;

  const _Polaroid({
    super.key,
    required this.memory,
    required this.width,
    required this.captionHeight,
    required this.develop,
    required this.developAnimation,
    required this.stickers,
    required this.note,
    this.notePop,
    this.small = false,
  });

  @override
  Widget build(BuildContext context) {
    final pad = small ? 7.0 : 12.0;
    final caption = (memory.caption?.trim().isNotEmpty ?? false)
        ? memory.caption!.trim()
        : '${memory.author.name.split(' ').first} · ${formatMonthDay(memory.capturedAt)}';
    final photo = Image.network(
      SonderApi.instance.imageUrl(memory.imageUrl!),
      fit: BoxFit.cover,
      errorBuilder: (context, error, stack) => const ColoredBox(
        color: Color(0xFFE8E1D3),
        child: Center(child: Icon(Icons.photo_outlined, color: Colors.black26, size: 40)),
      ),
    );
    return SizedBox(
      width: width,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            padding: EdgeInsets.fromLTRB(pad, pad, pad, 0),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFDF7),
              borderRadius: BorderRadius.circular(small ? 4 : 6),
              boxShadow: const [
                BoxShadow(color: Color(0x383C280A), blurRadius: 30, offset: Offset(0, 14)),
                BoxShadow(color: Color(0x0D000000), spreadRadius: 1),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 3 / 4,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: develop != null
                        ? _Developing(amount: develop!, child: photo)
                        : AnimatedBuilder(
                            animation: developAnimation,
                            builder: (context, child) => _Developing(amount: developAnimation.value, child: child!),
                            child: photo,
                          ),
                  ),
                ),
                SizedBox(
                  height: captionHeight,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Caveat',
                            fontSize: small ? 18 : 30,
                            color: const Color(0xFF2B2B2B),
                            height: 1,
                          ),
                        ),
                      ),
                      if (stickers.isNotEmpty)
                        Text(
                          stickers.take(5).join(),
                          key: Key('polaroid-stickers-${memory.id}'),
                          style: TextStyle(fontSize: small ? 13 : 20, letterSpacing: -3),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Who took it.
          Positioned(
            right: small ? -7 : -10,
            top: small ? -7 : -10,
            child: Container(
              width: small ? 28 : 40,
              height: small ? 28 : 40,
              decoration: AppTheme.sticker(AppTheme.tint(memory.author.color), circle: true, border: 2.5, offset: 2),
              child: Center(
                child: Text(
                  memory.author.initial,
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: small ? 12 : 17, color: AppTheme.kInk),
                ),
              ),
            ),
          ),
          if (note != null && !small)
            Positioned(
              left: -14,
              bottom: captionHeight + 4,
              child: _StickyNote(note: note!, pop: notePop, key: Key('polaroid-note-${memory.id}')),
            ),
        ],
      ),
    );
  }
}

/// A photo developing like instant film: dark and blurry at first, clearing from the middle out.
class _Developing extends StatelessWidget {
  final double amount; // 0 = just came out, 1 = developed
  final Widget child;

  const _Developing({required this.amount, required this.child});

  @override
  Widget build(BuildContext context) {
    if (amount >= 1) return child;
    final d = 1 - amount;
    final s = 1 - d * 0.9; // saturation
    const r = 0.2126, g = 0.7152, b = 0.0722;
    final warm = d * 18;
    final matrix = <double>[
      r * (1 - s) + s,
      g * (1 - s),
      b * (1 - s),
      0,
      warm,
      r * (1 - s),
      g * (1 - s) + s,
      b * (1 - s),
      0,
      warm * 0.6,
      r * (1 - s),
      g * (1 - s),
      b * (1 - s) + s,
      0,
      0,
      0,
      0,
      0,
      1,
      0,
    ];
    final a1 = (d * 1.7 - 0.7).clamp(0.0, 1.0);
    final a2 = (d * 1.25).clamp(0.0, 1.0);
    return Stack(
      fit: StackFit.expand,
      children: [
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: d * 2.5, sigmaY: d * 2.5),
          child: ColorFiltered(colorFilter: ColorFilter.matrix(matrix), child: child),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0, -0.1),
              radius: 0.9,
              colors: [
                const Color(0xFF2B2922).withValues(alpha: a1),
                const Color(0xFF2B2922).withValues(alpha: a2),
              ],
              stops: const [0, 0.75],
            ),
          ),
        ),
      ],
    );
  }
}

class _StickyNote extends StatelessWidget {
  final _Note note;
  final Animation<double>? pop;

  const _StickyNote({super.key, required this.note, this.pop});

  @override
  Widget build(BuildContext context) {
    final body = Container(
      constraints: const BoxConstraints(maxWidth: 210),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF3A8),
        border: Border.all(color: AppTheme.kInk, width: 2),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(4),
          topRight: Radius.circular(14),
          bottomLeft: Radius.circular(14),
          bottomRight: Radius.circular(14),
        ),
        boxShadow: const [BoxShadow(color: AppTheme.kInk, offset: Offset(3, 3))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            note.text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontFamily: 'Caveat', fontSize: 22, height: 1, color: AppTheme.kInk),
          ),
          const SizedBox(height: 3),
          Text(
            note.byline,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: Color(0xFF7A6A20),
            ),
          ),
        ],
      ),
    );
    final animation = pop;
    if (animation == null) return Transform.rotate(angle: -4 * math.pi / 180, child: body);
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) => Transform.rotate(
        angle: -4 * math.pi / 180,
        alignment: Alignment.bottomLeft,
        child: Transform.scale(
          scale: const Cubic(0.2, 1.6, 0.4, 1).transform(animation.value),
          alignment: Alignment.bottomLeft,
          child: child,
        ),
      ),
      child: body,
    );
  }
}

/// "Everyone's photos": small prints in a grid, with a button per person to show only theirs.
class _EveryonesPhotos extends StatefulWidget {
  final Moment moment;
  final List<Memory> memories;
  final Map<String, List<String>> stickers;
  final int current;

  const _EveryonesPhotos({required this.moment, required this.memories, required this.stickers, required this.current});

  @override
  State<_EveryonesPhotos> createState() => _EveryonesPhotosState();
}

class _EveryonesPhotosState extends State<_EveryonesPhotos> {
  String? _person; // author id, or null for everyone

  @override
  Widget build(BuildContext context) {
    final people = <String, AppUser>{for (final m in widget.memories) m.author.id: m.author};
    final shown = [
      for (var i = 0; i < widget.memories.length; i++)
        if (_person == null || widget.memories[i].author.id == _person) i,
    ];
    final light = !AppTheme.isDark;
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: Container(
        key: const Key('polaroid-everyone'),
        decoration: BoxDecoration(
          color: light ? null : AppTheme.kBackground,
          gradient: light
              ? const RadialGradient(center: Alignment(0, -0.6), colors: [Color(0xFFFFFBF2), Color(0xFFF2E9D8)])
              : null,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
          border: Border(top: BorderSide(color: AppTheme.kBorder, width: 3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 46,
                height: 5,
                margin: const EdgeInsets.only(top: 10),
                decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(3)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 10, 0),
              child: Row(
                children: [
                  Expanded(child: Text("Everyone's photos", style: AppTheme.display(28))),
                  IconButton(
                    key: const Key('polaroid-everyone-close'),
                    icon: Icon(Icons.close_rounded, color: AppTheme.kTextPrimary),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: Text(
                '${widget.moment.title} · ${countLabel(widget.memories.length, 'photo', 'photos')} from '
                '${countLabel(people.length, 'person', 'people')}',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppTheme.kTextSecondary),
              ),
            ),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  _chip('Everyone', null),
                  for (final person in people.values) _chip(person.name.split(' ').first, person.id),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 18,
                  crossAxisSpacing: 16,
                  childAspectRatio: 0.66,
                ),
                itemCount: shown.length,
                itemBuilder: (context, k) {
                  final i = shown[k];
                  final memory = widget.memories[i];
                  return LayoutBuilder(
                    builder: (context, box) => GestureDetector(
                      key: Key('polaroid-thumb-${memory.id}'),
                      onTap: () => Navigator.pop(context, i),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: _Polaroid(
                          memory: memory,
                          width: box.maxWidth,
                          captionHeight: 34,
                          develop: 1,
                          developAnimation: const AlwaysStoppedAnimation(1),
                          stickers: widget.stickers[memory.id] ?? const [],
                          note: null,
                          small: true,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, String? id) {
    final on = _person == id;
    return Padding(
      padding: const EdgeInsets.only(right: 6, bottom: 4),
      child: GestureDetector(
        key: Key('polaroid-chip-${id ?? 'all'}'),
        onTap: () => setState(() => _person = id),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: AppTheme.sticker(on ? AppTheme.kSunshine : AppTheme.kSurface, radius: 99, border: 2, offset: 0),
          child: Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 13,
              color: on ? AppTheme.kInk : AppTheme.kTextPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
