import 'package:flutter/material.dart';

import '../orbit_theme.dart';

enum ShareAction { moment, trailLink, system, trailFile, program }

Future<ShareAction?> showTrailShareMenu({
  required BuildContext context,
  required Offset position,
  required OrbitTheme palette,
  required bool hasDraft,
  required bool hasImports,
  required bool canSystemShare,
}) {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final label = TextStyle(
    fontFamily: palette.uiFont,
    fontSize: 13,
    fontWeight: FontWeight.normal,
    color: palette.ink,
  );
  final note = label.copyWith(fontSize: 12, color: palette.secondary);
  return showMenu<ShareAction>(
    context: context,
    position: RelativeRect.fromSize(
      Rect.fromPoints(position, position),
      overlay.size,
    ),
    color: palette.ground,
    elevation: 3,
    shape: RoundedRectangleBorder(
      side: BorderSide(color: palette.secondary, width: palette.hairline),
      borderRadius: BorderRadius.circular(2),
    ),
    constraints: const BoxConstraints(minWidth: 240, maxWidth: 320),
    items: [
      PopupMenuItem(
        enabled: false,
        height: 32,
        child: Text('Share', style: note.copyWith(fontStyle: FontStyle.italic)),
      ),
      if (hasDraft)
        PopupMenuItem(
          enabled: false,
          child: Text(
            'Links and trails omit the draft. Save program keeps it.',
            style: note,
          ),
        ),
      PopupMenuItem(
        value: ShareAction.moment,
        height: 44,
        child: Text('Link to this moment', style: label),
      ),
      PopupMenuItem(
        value: ShareAction.trailLink,
        height: 44,
        child: Text('Link with full trail', style: label),
      ),
      if (canSystemShare)
        PopupMenuItem(
          value: ShareAction.system,
          height: 44,
          child: Text('System share · this moment', style: label),
        ),
      const PopupMenuDivider(height: 1),
      PopupMenuItem(
        value: ShareAction.trailFile,
        height: 44,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Save trail (.isn)', style: label),
            if (hasImports) Text('Includes pinned imports.', style: note),
          ],
        ),
      ),
      PopupMenuItem(
        value: ShareAction.program,
        height: 44,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Save program (.isn)', style: label),
            if (hasImports)
              Text('Source only; use Save trail for imports.', style: note),
          ],
        ),
      ),
      PopupMenuItem(
        enabled: false,
        height: 40,
        child: Text('Save reading unavailable', style: note),
      ),
      PopupMenuItem(
        enabled: false,
        height: 40,
        child: Text('Save image unavailable', style: note),
      ),
    ],
  );
}
