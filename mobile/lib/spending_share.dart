import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:material_ui/material_ui.dart';

import 'carbon.dart';

enum ShareFormat { text, image }

Future<ShareFormat?> chooseShareFormat(BuildContext context) =>
    showModalBottomSheet<ShareFormat>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            const Text('Share spending summary', style: heading),
            const SizedBox(height: 16),
            ListTile(
              leading: const Icon(Icons.notes_rounded),
              title: const Text('Share as Text'),
              onTap: () => Navigator.pop(context, ShareFormat.text),
            ),
            const SizedBox(height: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                boxShadow: const [
                  BoxShadow(color: Color(0x1affffff), blurRadius: 18),
                ],
              ),
              child: Material(
                color: const Color(0xff24262a),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: Colors.white24),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: const Icon(Icons.image_outlined),
                  title: const Text('Share as Image'),
                  trailing: const Icon(
                    Icons.auto_awesome,
                    color: ice,
                    size: 22,
                    shadows: [Shadow(color: Colors.white54, blurRadius: 10)],
                  ),
                  onTap: () => Navigator.pop(context, ShareFormat.image),
                ),
              ),
            ),
          ],
        ),
      ),
    );

List<MapEntry<String, int>> ringGroups(List<MapEntry<String, int>> groups) =>
    groups.length <= 4
    ? groups
    : [
        ...groups.take(3),
        MapEntry(
          'other',
          groups.skip(3).fold<int>(0, (sum, e) => sum + e.value),
        ),
      ];

// Paint the same card outside the viewport so sharing also works after
// scrolling past the chart. Isolate its animation state from the live tab.
Future<Uint8List> spendingPng(BuildContext context, Widget card) async {
  final key = GlobalKey();
  final media = MediaQuery.of(context);
  final width = media.size.width.clamp(360.0, 540.0);
  final entry = OverlayEntry(
    builder: (_) => Positioned(
      left: 0,
      top: 0,
      width: width,
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: Transform.translate(
            offset: Offset(-width - 100, 0),
            child: RepaintBoundary(
              key: key,
              child: MediaQuery(
                data: media.copyWith(disableAnimations: true),
                child: PageStorage(
                  bucket: PageStorageBucket(),
                  child: ColoredBox(
                    color: coal,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: card,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  Overlay.of(context).insert(entry);
  try {
    await WidgetsBinding.instance.endOfFrame;
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    return await _encodeChart(boundary);
  } finally {
    entry.remove();
    entry.dispose();
  }
}

Future<Uint8List> _encodeChart(RenderRepaintBoundary boundary) async {
  final image = await boundary.toImage(pixelRatio: 3);
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw StateError('PNG encoding failed');
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } finally {
    image.dispose();
  }
}
