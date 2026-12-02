import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Sonder's instant camera, in the app's sticker style: a cream body with a thick outline, the app icon's
/// sunset stripes, a navy lens with a yellow ring and "sonder" on the front. Drawn at 250 x 138 and
/// scaled to [width]. Photos come out of the slot at the bottom (see PolaroidViewerScreen).
class InstantCamera extends StatelessWidget {
  final double width;

  const InstantCamera({super.key, this.width = 250});

  static const _ink = AppTheme.kInk;
  static const _paper = Color(0xFFFFF6E8);
  static const _navy = Color(0xFF1E2240);
  static const _coral = Color(0xFFFF8E6E);
  static const _sun = Color(0xFFFFD84D);
  static const _mint = Color(0xFF6FD3A8);
  static const _peri = Color(0xFF8E9CFF);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: width * 138 / 250,
      child: FittedBox(
        child: SizedBox(
          width: 250,
          height: 138,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Body, with a white top and the stripes.
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(
                    color: _paper,
                    border: Border.all(color: _ink, width: 3),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(30), bottom: Radius.circular(22)),
                    boxShadow: const [BoxShadow(color: _ink, offset: Offset(6, 6))],
                  ),
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(27), bottom: Radius.circular(19)),
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          height: 46,
                          child: Container(
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              border: Border(bottom: BorderSide(color: _ink, width: 3)),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 23,
                          top: 43,
                          bottom: 0,
                          width: 30,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final c in const [_coral, _sun, _mint, _peri]) Expanded(child: ColoredBox(color: c)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Viewfinder.
              Positioned(
                left: 22,
                top: 11,
                width: 30,
                height: 22,
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A3066),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: _ink, width: 3),
                  ),
                ),
              ),
              // Flash.
              Positioned(
                right: 20,
                top: 9,
                width: 50,
                height: 28,
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: _ink, width: 3),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < 6; i++)
                        Expanded(
                          flex: i.isEven ? 5 : 3,
                          child: ColoredBox(color: i.isEven ? const Color(0xFFFFF9D6) : const Color(0xFFFFE98A)),
                        ),
                    ],
                  ),
                ),
              ),
              // Lens.
              Positioned(
                left: 125 - 43,
                top: 26,
                width: 86,
                height: 86,
                child: Container(
                  decoration: BoxDecoration(
                    color: _navy,
                    shape: BoxShape.circle,
                    border: Border.all(color: _ink, width: 3),
                    boxShadow: const [BoxShadow(color: _ink, offset: Offset(3, 3))],
                  ),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: _sun, width: 5),
                              gradient: const RadialGradient(
                                colors: [Color(0xFF3D4A8F), Color(0xFF3D4A8F), Color(0xFF141836), Color(0xFF141836)],
                                stops: [0, 0.4, 0.44, 1],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 21,
                        top: 17,
                        child: Transform.rotate(
                          angle: -30 * math.pi / 180,
                          child: Container(
                            width: 14,
                            height: 9,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.75),
                              borderRadius: const BorderRadius.all(Radius.elliptical(7, 4.5)),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Shutter button.
              Positioned(
                right: 24,
                top: 62,
                width: 26,
                height: 26,
                child: Container(
                  decoration: BoxDecoration(
                    color: _coral,
                    shape: BoxShape.circle,
                    border: Border.all(color: _ink, width: 3),
                  ),
                ),
              ),
              const Positioned(
                right: 16,
                bottom: 22,
                child: Text(
                  'sonder',
                  style: TextStyle(fontFamily: AppTheme.displayFont, fontSize: 17, color: _ink, height: 1),
                ),
              ),
              // The slot the photos come out of.
              Positioned(
                left: 34,
                right: 34,
                bottom: 10,
                height: 8,
                child: Container(
                  decoration: BoxDecoration(color: _ink, borderRadius: BorderRadius.circular(5)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
