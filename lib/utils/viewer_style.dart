import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How an opened capsule's photos are shown (Profile → Photo viewer).
/// - [polaroid] (default): each photo slides out of an instant camera and develops; drag to the next one.
/// - [story]: the full-screen slideshow that plays by itself.
enum PhotoViewerStyle { polaroid, story }

class ViewerStyleController {
  ViewerStyleController._();
  static final ViewerStyleController instance = ViewerStyleController._();

  static const _key = 'photo_viewer';

  final ValueNotifier<PhotoViewerStyle> style = ValueNotifier(PhotoViewerStyle.polaroid);

  Future<void> load() async {
    final saved = (await SharedPreferences.getInstance()).getString(_key);
    style.value = PhotoViewerStyle.values.firstWhere((s) => s.name == saved, orElse: () => PhotoViewerStyle.polaroid);
  }

  Future<void> set(PhotoViewerStyle value) async {
    style.value = value;
    await (await SharedPreferences.getInstance()).setString(_key, value.name);
  }

  bool get polaroid => style.value == PhotoViewerStyle.polaroid;
}
