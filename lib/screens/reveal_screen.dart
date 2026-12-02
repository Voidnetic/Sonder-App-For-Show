import 'package:flutter/material.dart';

import '../data/api_client.dart';
import '../data/models.dart';
import '../theme/app_theme.dart';
import '../utils/time_format.dart';
import '../utils/viewer_style.dart';
import '../widgets/instant_camera.dart';
import '../widgets/status_views.dart';
import 'memories_gallery_screen.dart';

class RevealScreen extends StatefulWidget {
  final Moment moment;

  const RevealScreen({super.key, required this.moment});

  @override
  State<RevealScreen> createState() => _RevealScreenState();
}

class _RevealScreenState extends State<RevealScreen> with SingleTickerProviderStateMixin {
  bool _isRevealed = false;
  bool _revealing = false;
  late Moment _moment;
  late AnimationController _shakeController;

  @override
  void initState() {
    super.initState();
    _moment = widget.moment;
    _shakeController = AnimationController(vsync: this, duration: const Duration(milliseconds: 100));
  }

  @override
  void dispose() {
    _shakeController.dispose();
    super.dispose();
  }

  Future<void> _shake() async {
    for (int i = 0; i < 3; i++) {
      await _shakeController.forward();
      await _shakeController.reverse();
    }
  }

  Future<void> _triggerReveal() async {
    if (_revealing) return;
    setState(() => _revealing = true);
    try {
      final results = await Future.wait<Object?>([SonderApi.instance.revealMoment(_moment.id), _shake()]);
      if (!mounted) return;
      setState(() {
        _moment = results.first as Moment;
        _isRevealed = true;
      });
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _revealing = false);
    }
  }

  void _explore() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (context) => MemoriesGalleryScreen(moment: _moment, playReveal: _polaroid),
      ),
    );
  }

  /// The Polaroid viewer is picked (Profile → Photo viewer): the camera stands in for the lock, and the
  /// photos come out of it once the moment opens.
  bool get _polaroid => ViewerStyleController.instance.polaroid;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.screenTint(AppTheme.kPaleYellow),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.close_rounded, color: AppTheme.kTextPrimary, size: 28),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedBuilder(
                  animation: _shakeController,
                  builder: (context, child) {
                    final dx = _shakeController.value * 12.0;
                    return Transform.translate(offset: Offset(dx, 0), child: child);
                  },
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 400),
                    transitionBuilder: (Widget child, Animation<double> animation) {
                      return ScaleTransition(scale: animation, child: child);
                    },
                    child: _polaroid
                        ? const Padding(
                            key: ValueKey('camera'),
                            padding: EdgeInsets.only(bottom: 8),
                            child: InstantCamera(width: 240),
                          )
                        : _isRevealed
                        ? Icon(Icons.lock_open_rounded, key: ValueKey("open"), size: 100, color: AppTheme.kTextPrimary)
                        : Icon(Icons.lock_rounded, key: ValueKey("closed"), size: 100, color: AppTheme.kTextPrimary),
                  ),
                ),
                const SizedBox(height: 32),
                Text(
                  _isRevealed ? "THE MOMENT IS UNLOCKED!" : "THE MOMENT IS READY",
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.5,
                    color: AppTheme.kTextSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                Text(_moment.title, style: AppTheme.display(38), textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text(
                  "${countLabel(_moment.memoryCount, 'memory', 'memories')} • ${countLabel(_moment.friendCount, 'friend', 'friends')}",
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.kTextSecondary),
                ),
                const SizedBox(height: 64),
                if (!_isRevealed)
                  GestureDetector(
                    onTap: _triggerReveal,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      decoration: BoxDecoration(
                        color: AppTheme.kPrimaryFill,
                        borderRadius: BorderRadius.circular(32),
                        border: Border.all(color: AppTheme.kBorder, width: 2),
                        boxShadow: const [BoxShadow(color: Colors.white, offset: Offset(6, 6))],
                      ),
                      child: Center(
                        child: _revealing
                            ? SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(color: AppTheme.kOnPrimary, strokeWidth: 3),
                              )
                            : Text(
                                "REVEAL",
                                style: TextStyle(
                                  color: AppTheme.kOnPrimary,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 2,
                                ),
                              ),
                      ),
                    ),
                  )
                else
                  GestureDetector(
                    onTap: _explore,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      decoration: AppTheme.sticker(AppTheme.kSoftMint, radius: 32),
                      child: Center(
                        child: Text(
                          _polaroid ? "DEVELOP THE PHOTOS 📸" : "EXPLORE MEMORIES ✨",
                          style: TextStyle(
                            color: AppTheme.kInk,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
