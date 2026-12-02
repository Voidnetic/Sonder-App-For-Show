import 'package:flutter/material.dart';

import '../data/models.dart';
import '../utils/viewer_style.dart';
import 'polaroid_viewer_screen.dart';
import 'story_viewer_screen.dart';

/// Opens an unlocked moment's photos at [index] in the viewer picked in Profile → Photo viewer:
/// the Polaroid prints (default) or the story-style slideshow. [firstReveal] is the first open right
/// after the reveal, when the Polaroid viewer brings each photo out of its camera.
Future<void> openPhotoViewer(
  BuildContext context, {
  required Moment moment,
  required List<Memory> memories,
  int index = 0,
  bool firstReveal = false,
  Future<void> Function(Memory memory)? onOptions,
}) {
  return Navigator.push(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) => ViewerStyleController.instance.polaroid
          ? PolaroidViewerScreen(
              moment: moment,
              memories: memories,
              initialIndex: index,
              firstReveal: firstReveal,
              onOptions: onOptions,
            )
          : StoryViewerScreen(moment: moment, memories: memories, initialIndex: index, onOptions: onOptions),
    ),
  );
}
