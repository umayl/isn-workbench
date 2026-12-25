/// "Draw this differently": the canvas's context menu of views, each with a live thumbnail of
/// the same reading at the same coordinate, and "Edit this view".
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../contracts/workbench.dart';
import 'thumbnail.dart';

/// What the menu returns besides a chosen view.
enum ViewMenuCommand { edit }

/// Opens the menu at [position] (global) over [views], with [displayed]'s view checked.
///
/// Hovering or focusing a view calls [onPreview] with it, so the canvas can draw it while the menu
/// is open; [onPreview] is called with `null` when the menu closes without a choice. Returns the
/// chosen [ViewState], [ViewMenuCommand.edit], or `null`. Choosing the displayed view returns
/// `null`: it is no decision.
Future<Object?> showDrawDifferently({
  required BuildContext context,
  required Offset position,
  required TrailContext displayed,
  required List<ViewState> views,
  required ThumbnailReader thumbnails,
  List<AxisCoordinate> trace = const [],
  void Function(ViewState? view)? onPreview,
}) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  // The view the canvas is previewing; the displayed view needs no preview.
  ViewState? shown;
  void preview(ViewState? view) {
    final next = view?.id == displayed.view.id ? null : view;
    if (next?.id == shown?.id) return;
    shown = next;
    onPreview?.call(next);
  }

  final choice = await showMenu<Object>(
    context: context,
    position: RelativeRect.fromSize(
      Rect.fromPoints(position, position),
      overlay.size,
    ),
    constraints: const BoxConstraints(minWidth: 240, maxWidth: 360),
    items: [
      const PopupMenuItem(enabled: false, child: Text('Draw this differently')),
      for (final view in views)
        PopupMenuItem<Object>(
          value: view,
          child: _ViewEntry(
            view: view,
            checked: view.id == displayed.view.id,
            scene: thumbnails.scene(displayed, view, trace: trace),
            onPreview: () => preview(view),
          ),
        ),
      const PopupMenuDivider(),
      const PopupMenuItem<Object>(
        value: ViewMenuCommand.edit,
        child: Text('Edit this view'),
      ),
    ],
  );
  if (choice is! ViewState || choice.id == displayed.view.id) preview(null);
  return choice is ViewState && choice.id == displayed.view.id ? null : choice;
}

class _ViewEntry extends StatefulWidget {
  const _ViewEntry({
    required this.view,
    required this.checked,
    required this.scene,
    required this.onPreview,
  });

  final ViewState view;
  final bool checked;
  final Future<ThumbnailScene?> scene;
  final VoidCallback onPreview;

  @override
  State<_ViewEntry> createState() => _ViewEntryState();
}

class _ViewEntryState extends State<_ViewEntry> {
  // The menu item's own focus node: keyboard traversal previews like hovering does.
  FocusNode? _item;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final item = Focus.maybeOf(context);
    if (item == _item) return;
    _item?.removeListener(_focusChanged);
    _item = item?..addListener(_focusChanged);
  }

  @override
  void dispose() {
    _item?.removeListener(_focusChanged);
    super.dispose();
  }

  void _focusChanged() {
    if (_item?.hasPrimaryFocus ?? false) widget.onPreview();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => widget.onPreview(),
    child: Semantics(
      selected: widget.checked,
      label: widget.checked
          ? '${widget.view.label}, current'
          : widget.view.label,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ViewThumbnail(scene: widget.scene),
          const SizedBox(width: 12),
          Flexible(
            child: Text(widget.view.label, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 8),
          if (widget.checked) const Icon(Icons.check, size: 16),
        ],
      ),
    ),
  );
}
