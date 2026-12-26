/// Controls for the Settings window: rows, sub-panels, toggles, drag
/// number fields and segmented choices. Every movement reads a motion token
/// and falls back to its reduced-motion substitute.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion.dart';
import '../preferences_scope.dart';
import '../settings_schema.dart';
import '../workbench_theme.dart';

extension SettingsContextX on BuildContext {
  WorkbenchTheme get wb => WorkbenchTheme.of(this);
  WorkbenchMotion get motion => PreferencesScope.motion(this);
  double get minTarget =>
      PreferencesScope.of(this).value(Settings.minimumTarget);
}

TextStyle labelStyle(BuildContext context) =>
    TextStyle(color: context.wb.chromeText, fontSize: 13.5, height: 1.3);

TextStyle descriptionStyle(BuildContext context) =>
    TextStyle(color: context.wb.chromeDescription, fontSize: 12, height: 1.35);

TextStyle headingStyle(BuildContext context) => TextStyle(
  color: context.wb.chromeText,
  fontSize: 22,
  fontFamily: context.wb.font('global.font.display'),
  height: 1.2,
);

TextStyle monoStyle(BuildContext context, {double size = 12}) => TextStyle(
  color: context.wb.chromeText,
  fontSize: size,
  fontFamily: context.wb.font('global.font.notation'),
);

/// Hover and focus feedback shared by every clickable surface.
class Hoverable extends StatefulWidget {
  const Hoverable({
    super.key,
    required this.child,
    this.onTap,
    this.selected = false,
    this.padding = EdgeInsets.zero,
    this.radius,
    this.semanticLabel,
    this.focusNode,
    this.autofocus = false,
    this.tooltip,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool selected;
  final EdgeInsets padding;
  final double? radius;
  final String? semanticLabel;
  final FocusNode? focusNode;
  final bool autofocus;
  final String? tooltip;

  @override
  State<Hoverable> createState() => _HoverableState();
}

class _HoverableState extends State<Hoverable> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    final hover = context.motion.of('hover');
    final animate = PreferencesScope.of(context).value(Settings.hoverMotion);
    final focusAlways =
        PreferencesScope.of(context).value(Settings.focusRing) == 'always';
    final showFocus = _focus &&
        (focusAlways ||
            FocusManager.instance.highlightMode ==
                FocusHighlightMode.traditional);
    final radius = BorderRadius.circular(widget.radius ?? wb.radius);
    Widget result = AnimatedContainer(
      duration: animate ? hover.duration : Duration.zero,
      curve: hover.curve,
      padding: widget.padding,
      decoration: BoxDecoration(
        color: widget.selected
            ? wb.chromeSelected
            : (_hover && widget.onTap != null ? wb.chromeHover : null),
        borderRadius: radius,
        border: Border.all(
          color: showFocus ? wb.focus : const Color(0x00000000),
          width: PreferencesScope.of(context).value(Settings.focusWidth),
        ),
      ),
      child: widget.child,
    );
    result = FocusableActionDetector(
      enabled: widget.onTap != null,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      mouseCursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      onFocusChange: (v) => setState(() => _focus = v),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) => widget.onTap?.call(),
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: result,
      ),
    );
    if (widget.tooltip != null) {
      result = Tooltip(
        message: widget.tooltip,
        waitDuration: Duration(
          milliseconds: PreferencesScope.of(context)
              .value(Settings.tooltipDelay)
              .round(),
        ),
        child: result,
      );
    }
    return Semantics(
      button: widget.onTap != null,
      selected: widget.selected,
      label: widget.semanticLabel,
      child: result,
    );
  }
}

/// A Blender-style collapsible sub-panel.
class SettingsPanel extends StatefulWidget {
  const SettingsPanel({
    super.key,
    required this.title,
    required this.children,
    this.initiallyOpen = true,
    this.trailing,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final bool initiallyOpen;
  final Widget? trailing;

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    final disclose = context.motion.of('disclose');
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: wb.chromePanel,
        border: Border.all(color: wb.chromeEdge, width: wb.hairline),
        borderRadius: BorderRadius.circular(wb.radius + 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Hoverable(
            onTap: () => setState(() => _open = !_open),
            semanticLabel:
                '${widget.title}, ${_open ? 'expanded' : 'collapsed'}',
            padding: const EdgeInsets.fromLTRB(8, 7, 10, 7),
            child: Row(
              children: [
                AnimatedRotation(
                  turns: _open ? 0.25 : 0,
                  duration: disclose.duration,
                  curve: disclose.curve,
                  child: Icon(
                    Icons.chevron_right,
                    size: 16,
                    color: wb.chromeLabel,
                  ),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    widget.title,
                    style: labelStyle(context)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                if (widget.subtitle case final subtitle?) ...[
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      subtitle,
                      style: descriptionStyle(context),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                const Spacer(),
                ?widget.trailing,
              ],
            ),
          ),
          ClipRect(
            child: AnimatedAlign(
              alignment: Alignment.topCenter,
              heightFactor: _open ? 1 : 0,
              duration: disclose.duration,
              curve: disclose.curve,
              child: AnimatedOpacity(
                opacity: _open ? 1 : 0,
                duration: disclose.duration,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _open || disclose.duration > Duration.zero
                        ? widget.children
                        : const [],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Label and description on the left, control on the right, with a
/// modified marker and per-row reset.
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.label,
    required this.control,
    this.description,
    this.modified = false,
    this.onReset,
    this.badges = const [],
    this.highlight,
  });

  final String label;
  final String? description;
  final Widget control;
  final bool modified;
  final VoidCallback? onReset;
  final List<Widget> badges;

  /// Search text to emphasise in the label.
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    final hover = context.motion.of('hover');
    final density = switch (PreferencesScope.of(context).value(Settings.density)) {
      'compact' => 3.0,
      'spacious' => 10.0,
      _ => 6.0,
    };
    return Semantics(
      container: true,
      label: modified ? '$label, modified' : label,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: density),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final narrow = constraints.maxWidth < 520;
            final text = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _Highlighted(label, highlight, labelStyle(context)),
                    ...badges,
                  ],
                ),
                if (description case final d? when d.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(d, style: descriptionStyle(context)),
                  ),
              ],
            );
            final marker = SizedBox(
              width: 28,
              child: AnimatedOpacity(
                opacity: modified ? 1 : 0,
                duration: hover.duration,
                child: modified && onReset != null
                    ? IconButton(
                        tooltip: 'Reset to default',
                        onPressed: onReset,
                        iconSize: 14,
                        visualDensity: VisualDensity.compact,
                        color: wb.modified,
                        icon: const Icon(Icons.undo),
                      )
                    : null,
              ),
            );
            if (narrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [Expanded(child: text), marker]),
                  const SizedBox(height: 6),
                  control,
                ],
              );
            }
            return Row(
              children: [
                if (modified)
                  Container(
                    width: 2,
                    height: 18,
                    margin: const EdgeInsets.only(right: 8),
                    color: wb.modified,
                  )
                else
                  const SizedBox(width: 10),
                Expanded(flex: 5, child: text),
                const SizedBox(width: 16),
                Expanded(
                  flex: 4,
                  child: Align(alignment: Alignment.centerLeft, child: control),
                ),
                marker,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Highlighted extends StatelessWidget {
  const _Highlighted(this.text, this.query, this.style);

  final String text;
  final String? query;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final q = query?.trim().toLowerCase() ?? '';
    final at = q.isEmpty ? -1 : text.toLowerCase().indexOf(q);
    if (at < 0) return Text(text, style: style);
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          TextSpan(text: text.substring(0, at)),
          TextSpan(
            text: text.substring(at, at + q.length),
            style: TextStyle(
              decoration: TextDecoration.underline,
              decorationColor: context.wb.chromeText,
              fontWeight: FontWeight.w700,
            ),
          ),
          TextSpan(text: text.substring(at + q.length)),
        ],
      ),
    );
  }
}

/// A small outlined label: "shared", "site only", "AA 5.2:1".
class SettingBadge extends StatelessWidget {
  const SettingBadge(this.text, {super.key, this.failing = false, this.tooltip});

  final String text;
  final bool failing;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    final colour = failing ? wb.error : wb.chromeDescription;
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: colour, width: wb.hairline),
        borderRadius: BorderRadius.circular(wb.radius),
      ),
      child: Text(
        text,
        style: TextStyle(color: colour, fontSize: 10.5, height: 1.2),
      ),
    );
    return tooltip == null ? badge : Tooltip(message: tooltip, child: badge);
  }
}

/// An animated on/off switch.
class ToggleControl extends StatelessWidget {
  const ToggleControl({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    final m = context.motion.of('valueMorph');
    return Semantics(
      toggled: value,
      label: label,
      child: Hoverable(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        padding: const EdgeInsets.all(4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: m.duration,
              curve: m.curve,
              width: 30,
              height: 16,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: value ? wb.chromeText : wb.control,
                border: Border.all(color: wb.controlEdge, width: wb.hairline),
                borderRadius: BorderRadius.circular(8),
              ),
              child: AnimatedAlign(
                duration: m.fadeOnly ? Duration.zero : m.duration,
                curve: m.curve,
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: value ? wb.chromePanel : wb.chromeLabel,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(value ? 'On' : 'Off', style: descriptionStyle(context)),
          ],
        ),
      ),
    );
  }
}

/// Segmented buttons for a small set of choices.
class ChoiceControl extends StatelessWidget {
  const ChoiceControl({
    super.key,
    required this.choices,
    required this.value,
    required this.onChanged,
    required this.label,
  });

  final List<({String value, String label})> choices;
  final String value;
  final ValueChanged<String>? onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    return Semantics(
      label: label,
      child: Container(
        decoration: BoxDecoration(
          color: wb.control,
          border: Border.all(color: wb.controlEdge, width: wb.hairline),
          borderRadius: BorderRadius.circular(wb.radius),
        ),
        padding: const EdgeInsets.all(2),
        child: Wrap(
          children: [
            for (final choice in choices)
              Hoverable(
                selected: choice.value == value,
                onTap: onChanged == null ? null : () => onChanged!(choice.value),
                semanticLabel: choice.label,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                child: Text(
                  choice.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: choice.value == value
                        ? wb.chromeText
                        : wb.chromeLabel,
                    fontWeight: choice.value == value
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Blender's number field: drag sideways to change, click to type, arrow
/// keys step, Esc cancels typing.
class NumberControl extends StatefulWidget {
  const NumberControl({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.onChanged,
    required this.label,
    this.decimals = 0,
    this.unit = '',
    this.width = 180,
  });

  final double value;
  final double min;
  final double max;
  final double step;
  final int decimals;
  final String unit;
  final String label;
  final double width;
  final ValueChanged<double>? onChanged;

  @override
  State<NumberControl> createState() => _NumberControlState();
}

class _NumberControlState extends State<NumberControl> {
  final _focus = FocusNode();
  final _text = TextEditingController();
  final _textFocus = FocusNode();
  bool _editing = false;
  bool _hover = false;
  double _dragStart = 0;
  double _dragDelta = 0;
  bool _dragged = false;

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  double _clamp(double v) {
    final stepped = (v / widget.step).round() * widget.step;
    return double.parse(
      stepped.clamp(widget.min, widget.max).toStringAsFixed(widget.decimals + 2),
    );
  }

  String _format(double v) => v.toStringAsFixed(widget.decimals);

  void _set(double v) {
    final next = _clamp(v);
    if (next != widget.value) widget.onChanged?.call(next);
  }

  void _startEditing() {
    if (widget.onChanged == null) return;
    setState(() {
      _editing = true;
      _text.text = _format(widget.value);
      _text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _text.text.length,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _textFocus.requestFocus());
  }

  void _finishEditing({bool commit = true}) {
    if (!_editing) return;
    if (commit) {
      final parsed = double.tryParse(_text.text.replaceAll(widget.unit, '').trim());
      if (parsed != null) _set(parsed);
    }
    setState(() => _editing = false);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    final enabled = widget.onChanged != null;
    final fraction = widget.max == widget.min
        ? 0.0
        : ((widget.value - widget.min) / (widget.max - widget.min)).clamp(0.0, 1.0);
    final m = context.motion.of('valueMorph');
    final valueText =
        '${_format(widget.value)}${widget.unit.isEmpty ? '' : ' ${widget.unit}'}';
    final Widget body;
    if (_editing) {
      body = TextField(
        controller: _text,
        focusNode: _textFocus,
        style: monoStyle(context, size: 12.5),
        textAlign: TextAlign.center,
        cursorColor: wb.chromeText,
        decoration: const InputDecoration(
          isDense: true,
          border: InputBorder.none,
          contentPadding: EdgeInsets.symmetric(vertical: 6),
        ),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'[0-9.\-]')),
        ],
        onSubmitted: (_) => _finishEditing(),
        onTapOutside: (_) => _finishEditing(),
      );
    } else {
      body = Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: Align(
              alignment: Alignment.centerLeft,
              child: AnimatedFractionallySizedBox(
                duration: m.duration,
                curve: m.curve,
                widthFactor: fraction,
                heightFactor: 1,
                child: ColoredBox(color: wb.controlFill),
              ),
            ),
          ),
          Row(
            children: [
              _Arrow(
                visible: _hover && enabled,
                icon: Icons.chevron_left,
                onTap: () => _set(widget.value - widget.step),
              ),
              Expanded(
                child: Text(
                  valueText,
                  textAlign: TextAlign.center,
                  style: monoStyle(context, size: 12.5).copyWith(
                    color: enabled ? wb.chromeText : wb.chromeDescription,
                  ),
                ),
              ),
              _Arrow(
                visible: _hover && enabled,
                icon: Icons.chevron_right,
                onTap: () => _set(widget.value + widget.step),
              ),
            ],
          ),
        ],
      );
    }
    return Semantics(
      slider: true,
      label: widget.label,
      value: valueText,
      increasedValue: _format(_clamp(widget.value + widget.step)),
      decreasedValue: _format(_clamp(widget.value - widget.step)),
      onIncrease: enabled ? () => _set(widget.value + widget.step) : null,
      onDecrease: enabled ? () => _set(widget.value - widget.step) : null,
      child: Focus(
        focusNode: _focus,
        canRequestFocus: enabled && !_editing,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowDown) {
            _set(widget.value - widget.step);
          } else if (key == LogicalKeyboardKey.arrowRight ||
              key == LogicalKeyboardKey.arrowUp) {
            _set(widget.value + widget.step);
          } else if (key == LogicalKeyboardKey.home) {
            _set(widget.min);
          } else if (key == LogicalKeyboardKey.end) {
            _set(widget.max);
          } else if (key == LogicalKeyboardKey.enter) {
            _startEditing();
          } else {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.handled;
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                _finishEditing(commit: false),
          },
          child: MouseRegion(
            cursor: enabled
                ? (_editing ? SystemMouseCursors.text : SystemMouseCursors.resizeLeftRight)
                : MouseCursor.defer,
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: GestureDetector(
              onHorizontalDragStart: enabled && !_editing
                  ? (d) {
                      _dragStart = widget.value;
                      _dragDelta = 0;
                      _dragged = false;
                      _focus.requestFocus();
                    }
                  : null,
              onHorizontalDragUpdate: enabled && !_editing
                  ? (d) {
                      _dragDelta += d.delta.dx;
                      _dragged = true;
                      final fine = HardwareKeyboard.instance.isShiftPressed;
                      final perPixel = (widget.max - widget.min) /
                          (fine ? 2000 : 300);
                      _set(_dragStart +
                          (_dragDelta * perPixel).clamp(-1e9, 1e9));
                    }
                  : null,
              onTap: enabled && !_editing
                  ? () {
                      if (!_dragged) _startEditing();
                      _dragged = false;
                    }
                  : null,
              dragStartBehavior: DragStartBehavior.down,
              child: ListenableBuilder(
                listenable: _focus,
                builder: (context, child) => Container(
                  width: widget.width,
                  height: 26,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: wb.control,
                    border: Border.all(
                      color: _focus.hasFocus ? wb.focus : wb.controlEdge,
                      width: _focus.hasFocus
                          ? PreferencesScope.of(context).value(Settings.focusWidth)
                          : wb.hairline,
                    ),
                    borderRadius: BorderRadius.circular(wb.radius),
                  ),
                  child: child,
                ),
                child: body,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Arrow extends StatelessWidget {
  const _Arrow({required this.visible, required this.icon, required this.onTap});

  final bool visible;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: visible ? 1 : 0,
    duration: context.motion.of('hover').duration,
    child: GestureDetector(
      onTap: visible ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 20,
        height: 26,
        child: Icon(icon, size: 14, color: context.wb.chromeLabel),
      ),
    ),
  );
}

/// A plain text button styled by the Interface region.
class SettingsButton extends StatelessWidget {
  const SettingsButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.icon,
    this.emphasis = false,
    this.tooltip,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool emphasis;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final wb = context.wb;
    final underline = PreferencesScope.of(context)
        .value(Settings.underlineActions);
    final colour = onPressed == null ? wb.chromeDescription : wb.chromeText;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: context.minTarget * 0.85),
      child: Hoverable(
        onTap: onPressed,
        tooltip: tooltip,
        semanticLabel: label,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: emphasis
                ? Border(bottom: BorderSide(color: colour, width: 1))
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: colour),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    color: colour,
                    fontSize: 13,
                    fontWeight: emphasis ? FontWeight.w600 : FontWeight.w400,
                    decoration: underline ? TextDecoration.underline : null,
                    decorationColor: colour,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Builds the right control for any [SettingDef] in the registry.
class SettingTile extends StatelessWidget {
  const SettingTile(this.setting, {super.key, this.highlight});

  final SettingDef<Object> setting;
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    final store = PreferencesScope.of(context);
    final s = setting;
    final Widget control = switch (s) {
      BoolSetting() => ToggleControl(
        label: s.label,
        value: store.value(s),
        onChanged: (v) => store.setValue(s, v),
      ),
      NumberSetting() => NumberControl(
        label: s.label,
        value: store.value(s),
        min: s.min,
        max: s.max,
        step: s.step,
        decimals: s.decimals,
        unit: s.unit,
        onChanged: (v) => store.setValue(s, v),
      ),
      ChoiceSetting() => ChoiceControl(
        label: s.label,
        choices: s.choices,
        value: store.value(s),
        onChanged: (v) => store.setValue(s, v),
      ),
    };
    return SettingRow(
      label: s.label,
      description: s.description,
      control: control,
      highlight: highlight,
      modified: store.isModified(s),
      onReset: () => store.resetValue(s),
    );
  }
}
