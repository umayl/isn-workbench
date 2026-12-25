/// Every non-theme preference, organised by the region it changes. The
/// Settings window, search, persistence and reset all read this registry.
library;

enum SettingsSection {
  interface('Interface', 'Text size, density, hints and focus', 'Workbench'),
  theme('Theme', 'Light, dark and custom themes, region by region', 'Workbench'),
  type('Type', 'Faces and sizes for the interface, notation and coordinate', 'Workbench'),
  motion('Motion', 'Animation, reduced motion and scrolling', 'Workbench'),
  layout('Layout', 'Where the notation, trail and coordinate sit', 'Workbench'),
  accessibility('Accessibility', 'Targets, focus, announcements', 'Workbench'),
  canvas('Canvas', 'Grid, camera, picking and stale marks', 'Regions'),
  notation('Notation', 'The ISN source editor', 'Regions'),
  readings('Coordinate & readings', 'The current coordinate and values', 'Regions'),
  trail('Trail', 'The returnable record of decisions', 'Regions'),
  views('Views', 'Default view and live preview', 'Regions'),
  keyboard('Keyboard', 'Every shortcut, remappable', 'Input'),
  system('Save & load', 'Where preferences live; export, import, reset', 'System');

  const SettingsSection(this.label, this.description, this.group);

  final String label;
  final String description;
  final String group;
}

sealed class SettingDef<T extends Object> {
  const SettingDef(
    this.id,
    this.section,
    this.group,
    this.label,
    this.defaultValue, {
    this.description = '',
    this.keywords = const [],
  });

  final String id;
  final SettingsSection section;

  /// The sub-panel inside the section.
  final String group;
  final String label;
  final T defaultValue;
  final String description;
  final List<String> keywords;

  /// Coerces stored JSON, or null when it is not a valid value.
  T? read(Object? json);

  Object toJson(T value) => value;

  String describe(T value);

  bool matches(String query) {
    final q = query.toLowerCase();
    return [
      label,
      description,
      group,
      section.label,
      ...keywords,
    ].any((text) => text.toLowerCase().contains(q));
  }
}

final class BoolSetting extends SettingDef<bool> {
  const BoolSetting(
    super.id,
    super.section,
    super.group,
    super.label,
    super.defaultValue, {
    super.description,
    super.keywords,
  });

  @override
  bool? read(Object? json) => json is bool ? json : null;

  @override
  String describe(bool value) => value ? 'On' : 'Off';
}

final class NumberSetting extends SettingDef<double> {
  const NumberSetting(
    super.id,
    super.section,
    super.group,
    super.label,
    super.defaultValue, {
    required this.min,
    required this.max,
    required this.step,
    this.unit = '',
    this.decimals = 0,
    super.description,
    super.keywords,
  });

  final double min;
  final double max;
  final double step;
  final String unit;
  final int decimals;

  @override
  double? read(Object? json) =>
      json is num && json >= min && json <= max ? json.toDouble() : null;

  double clamp(double value) {
    final stepped = (value / step).round() * step;
    return double.parse(stepped.clamp(min, max).toStringAsFixed(decimals + 2));
  }

  @override
  String describe(double value) =>
      '${value.toStringAsFixed(decimals)}${unit.isEmpty ? '' : ' $unit'}';
}

typedef Choice = ({String value, String label});

final class ChoiceSetting extends SettingDef<String> {
  const ChoiceSetting(
    super.id,
    super.section,
    super.group,
    super.label,
    super.defaultValue, {
    required this.choices,
    super.description,
    super.keywords,
  });

  final List<Choice> choices;

  @override
  String? read(Object? json) =>
      choices.any((c) => c.value == json) ? json as String : null;

  @override
  String describe(String value) =>
      choices.firstWhere((c) => c.value == value).label;
}

const _i = SettingsSection.interface;
const _ty = SettingsSection.type;
const _m = SettingsSection.motion;
const _l = SettingsSection.layout;
const _a = SettingsSection.accessibility;
const _c = SettingsSection.canvas;
const _n = SettingsSection.notation;
const _r = SettingsSection.readings;
const _t = SettingsSection.trail;
const _v = SettingsSection.views;
const _s = SettingsSection.system;

/// Typed handles for the shell and regions.
abstract final class Settings {
  static const textScale = NumberSetting(
    'interface.textScale', _ty, 'Sizes', 'Text size', 1,
    min: 0.8, max: 2, step: 0.05, unit: '×', decimals: 2,
    description: 'Scales every label, reading and the notation together',
    keywords: ['zoom', 'font size', 'scale', 'bigger', 'accessibility'],
  );
  static const density = ChoiceSetting(
    'interface.density', _i, 'Layout', 'Density', 'comfortable',
    choices: [
      (value: 'compact', label: 'Compact'),
      (value: 'comfortable', label: 'Comfortable'),
      (value: 'spacious', label: 'Spacious'),
    ],
    description: 'Row height and padding in panels and menus',
    keywords: ['spacing', 'padding', 'rows'],
  );
  static const regionEdges = BoolSetting(
    'interface.regionEdges', _i, 'Layout', 'Region edges', true,
    description: 'Hairlines between the canvas, notation and trail',
    keywords: ['borders', 'separators', 'lines'],
  );
  static const tooltipDelay = NumberSetting(
    'interface.tooltipDelay', _i, 'Hints', 'Tooltip delay', 600,
    min: 0, max: 2000, step: 50, unit: 'ms',
    keywords: ['hover', 'hint'],
  );
  static const shortcutHints = BoolSetting(
    'interface.shortcutHints', _i, 'Hints', 'Show shortcuts', true,
    description: 'In menu rows, tooltips and Search actions',
    keywords: ['keyboard', 'keys', 'menu'],
  );
  static const studyLabel = BoolSetting(
    'interface.studyLabel', _i, 'Hints', 'Name the study in the window title',
    true,
    keywords: ['title', 'tab'],
  );

  static const reduceMotion = BoolSetting(
    'motion.reduce', _m, 'Reduced motion', 'Reduce motion', false,
    description: 'Movement becomes a crossfade or an instant change. Playback '
        'becomes “Step coordinate”.',
    keywords: ['animation', 'accessibility', 'vestibular', 'reduce'],
  );
  static const followSystemMotion = BoolSetting(
    'motion.followSystem', _m, 'Reduced motion',
    'Also reduce when the system asks', true,
    description: 'Honours the operating system or browser setting',
    keywords: ['prefers-reduced-motion', 'os', 'accessibility'],
  );
  static const motionSpeed = NumberSetting(
    'motion.speed', _m, 'Animation', 'Duration scale', 1,
    min: 0.25, max: 3, step: 0.05, unit: '×', decimals: 2,
    description: 'Multiplies every theme duration; springs keep their physics',
    keywords: ['speed', 'slow', 'fast', 'timing'],
  );
  static const smoothScroll = BoolSetting(
    'motion.smoothScroll', _m, 'Scrolling', 'Smooth wheel scrolling', true,
    description: 'Always instant with reduced motion',
    keywords: ['scroll', 'wheel', 'trackpad'],
  );
  static const hoverMotion = BoolSetting(
    'motion.hover', _m, 'Animation', 'Animate hover highlights', true,
    keywords: ['pointer', 'highlight'],
  );

  static const minimumTarget = NumberSetting(
    'a11y.minimumTarget', _a, 'Pointer', 'Minimum target size', 32,
    min: 24, max: 56, step: 2, unit: 'px',
    description: 'Smallest hit area for any control, never below WCAG’s 24',
    keywords: ['touch', 'hitbox', 'click', 'tap'],
  );
  static const focusRing = ChoiceSetting(
    'a11y.focusRing', _a, 'Focus', 'Focus outline', 'keyboard',
    choices: [
      (value: 'keyboard', label: 'When using the keyboard'),
      (value: 'always', label: 'Always'),
    ],
    keywords: ['outline', 'keyboard', 'visible'],
  );
  static const focusWidth = NumberSetting(
    'a11y.focusWidth', _a, 'Focus', 'Focus outline width', 1.5,
    min: 1, max: 4, step: 0.5, unit: 'px', decimals: 1,
    keywords: ['outline', 'thickness'],
  );
  static const underlineActions = BoolSetting(
    'a11y.underlineActions', _a, 'Text', 'Underline text buttons', false,
    description: 'Marks actionable text without relying on position',
    keywords: ['links', 'buttons'],
  );
  static const readingVerbosity = ChoiceSetting(
    'a11y.verbosity', _a, 'Screen readers', 'Reading announcements', 'brief',
    choices: [
      (value: 'brief', label: 'Value only'),
      (value: 'detailed', label: 'Value, exactness and source'),
    ],
    description: 'Announced when you release the scrubber',
    keywords: ['screen reader', 'nvda', 'voiceover', 'announce'],
  );

  static const showGrid = BoolSetting(
    'canvas.grid', _c, 'Drawing', 'Grid', true,
    keywords: ['dots', 'background'],
  );
  static const showAxes = BoolSetting(
    'canvas.axes', _c, 'Drawing', 'Axes', true,
    keywords: ['floor', 'origin'],
  );
  static const staleStyle = ChoiceSetting(
    'canvas.staleStyle', _c, 'Drawing', 'Stale marks', 'dashed',
    choices: [
      (value: 'dashed', label: 'Dashed'),
      (value: 'hollow', label: 'Hollow'),
    ],
    description: 'Marks that depend on a broken span while the draft has an '
        'error. The rest of the canvas is never dimmed.',
    keywords: ['error', 'draft', 'invalid', 'outdated'],
  );
  static const zoomStep = NumberSetting(
    'canvas.zoomStep', _c, 'Camera', 'Zoom step', 1.25,
    min: 1.05, max: 2, step: 0.05, unit: '×', decimals: 2,
    description: 'For + and − and the zoom control',
    keywords: ['camera', 'scale', 'magnify'],
  );
  static const zoomToPointer = BoolSetting(
    'canvas.zoomToPointer', _c, 'Camera', 'Zoom towards the pointer', true,
    keywords: ['camera', 'wheel'],
  );
  static const pickRadius = NumberSetting(
    'canvas.pickRadius', _c, 'Picking', 'Pick radius', 12,
    min: 4, max: 32, step: 1, unit: 'px',
    description: 'How near the pointer must be to pick a mark',
    keywords: ['hit', 'select', 'click', 'touch'],
  );
  static const pickHighlight = BoolSetting(
    'canvas.pickHighlight', _c, 'Picking', 'Highlight the source of a mark',
    true,
    description: 'Lights the notation behind the mark under the pointer',
    keywords: ['provenance', 'hover', 'source'],
  );

  static const notationScale = NumberSetting(
    'notation.scale', _ty, 'Sizes', 'Notation size', 1,
    min: 0.75, max: 2, step: 0.05, unit: '×', decimals: 2,
    description: 'Relative to the theme’s notation size',
    keywords: ['font', 'code', 'editor'],
  );
  static const lineNumbers = BoolSetting(
    'notation.lineNumbers', _n, 'Text', 'Line numbers', true,
    keywords: ['gutter'],
  );
  static const wrap = BoolSetting(
    'notation.wrap', _n, 'Text', 'Wrap long lines', false,
    keywords: ['soft wrap', 'overflow'],
  );
  static const showWhitespace = BoolSetting(
    'notation.whitespace', _n, 'Text', 'Show whitespace', false,
    description: 'Source is kept exactly as typed, spaces included',
    keywords: ['tabs', 'spaces', 'invisible'],
  );
  static const tabWidth = ChoiceSetting(
    'notation.tabWidth', _n, 'Editing', 'Tab width', '2',
    choices: [
      (value: '2', label: '2'),
      (value: '4', label: '4'),
      (value: '8', label: '8'),
    ],
    keywords: ['indent', 'indentation'],
  );
  static const editPause = NumberSetting(
    'notation.editPause', _n, 'Editing', 'Check after typing pauses for', 250,
    min: 100, max: 2000, step: 50, unit: 'ms',
    description: 'Errors are underlined after this pause; the last valid '
        'model keeps showing meanwhile',
    keywords: ['diagnostics', 'errors', 'validate', 'delay', 'debounce'],
  );
  static const readmeOperators = BoolSetting(
    'notation.readmeOperators', _n, 'Display', 'Show README operators', true,
    description: 'Shows ⇒ · − for the core’s ASCII => * -. Source text is '
        'never changed.',
    keywords: ['ligatures', 'symbols', 'ascii', 'unicode'],
  );
  static const atRest = ChoiceSetting(
    'notation.atRest', _l, 'Regions', 'Notation at rest', 'shown',
    choices: [
      (value: 'shown', label: 'Shown'),
      (value: 'collapsed', label: 'Collapsed until asked'),
    ],
    description: 'Always reachable from ISN source either way',
    keywords: ['hide', 'source', 'layout'],
  );

  static const approximateDecimals = NumberSetting(
    'readings.decimals', _r, 'Readings', 'Approximate readings: decimals', 2,
    min: 0, max: 12, step: 1,
    description: 'Display only; exact values and coordinates are never '
        'rounded',
    keywords: ['precision', 'rounding', 'digits', 'float'],
  );
  static const markApproximate = BoolSetting(
    'readings.markApproximate', _r, 'Readings', 'Mark approximate with ≈',
    true,
    keywords: ['exact', 'float', 'precision'],
  );
  static const coordinateScale = NumberSetting(
    'readings.coordinateScale', _ty, 'Sizes', 'Coordinate size', 1,
    min: 0.4, max: 1.5, step: 0.05, unit: '×', decimals: 2,
    keywords: ['big number', 'time', 'display'],
  );

  static const trailLabels = BoolSetting(
    'trail.labels', _t, 'Nodes', 'Labels', true,
    keywords: ['names', 'history'],
  );
  static const trailNumbers = BoolSetting(
    'trail.numbers', _t, 'Nodes', 'Revision numbers', true,
    keywords: ['history', 'ids'],
  );
  static const trailObservations = BoolSetting(
    'trail.observations', _t, 'Nodes', 'Show ◇ observations', true,
    description: 'Accepted views, probes and inspected readings',
    keywords: ['history', 'views', 'probe'],
  );
  static const trailTouched = BoolSetting(
    'trail.touched', _t, 'Nodes', 'Show what each edit touched', true,
    keywords: ['provenance', 'source', 'diff'],
  );

  static const defaultView = ChoiceSetting(
    'views.default', _v, 'Default', 'Default view', 'orbit',
    choices: [
      (value: 'orbit', label: 'View: ◠ Orbit'),
      (value: 'lanes', label: 'View: Lanes'),
    ],
    description: 'For studies that have not chosen one. Choosing a view in a '
        'study is recorded on its trail.',
    keywords: ['orbit', 'lanes', 'make default', 'projection'],
  );
  static const livePreview = BoolSetting(
    'views.livePreview', _v, 'Switching', 'Preview on the real canvas', true,
    description: 'Pointing at a View row redraws the canvas; Esc restores',
    keywords: ['hover', 'menu', 'draw this differently'],
  );

  static const restoreStudy = BoolSetting(
    'system.restoreStudy', _s, 'Startup', 'Reopen the last study', true,
    keywords: ['startup', 'session', 'launch'],
  );

  static const notationSide = ChoiceSetting(
    'layout.notation', _l, 'Regions', 'Notation', 'left',
    choices: [
      (value: 'left', label: 'Left'),
      (value: 'right', label: 'Right'),
      (value: 'bottom', label: 'Below'),
    ],
    description: 'Where the ISN source sits beside the canvas',
    keywords: ['editor', 'source', 'dock', 'panel', 'side'],
  );
  static const notationSpan = NumberSetting(
    'layout.notationSpan', _l, 'Regions', 'Notation share', 0.36,
    min: 0.2, max: 0.6, step: 0.02, decimals: 2,
    description: 'Fraction of the window the notation takes when shown',
    keywords: ['width', 'height', 'split', 'size'],
  );
  static const trailSide = ChoiceSetting(
    'layout.trail', _l, 'Regions', 'Trail', 'bottom',
    choices: [
      (value: 'bottom', label: 'Below'),
      (value: 'right', label: 'Right'),
      (value: 'left', label: 'Left'),
    ],
    description: 'The trail is always present; this only places it',
    keywords: ['history', 'dock', 'panel'],
  );
  static const coordinateCorner = ChoiceSetting(
    'layout.coordinate', _l, 'Regions', 'Coordinate', 'topRight',
    choices: [
      (value: 'topLeft', label: 'Top left'),
      (value: 'topRight', label: 'Top right'),
      (value: 'bottomLeft', label: 'Bottom left'),
      (value: 'bottomRight', label: 'Bottom right'),
    ],
    description: 'Corner of the canvas for the large current coordinate',
    keywords: ['time', 'big number', 'corner', 'position'],
  );
  static const scrubberEdge = ChoiceSetting(
    'layout.scrubber', _l, 'Regions', 'Scrubber', 'bottom',
    choices: [
      (value: 'bottom', label: 'Below the canvas'),
      (value: 'top', label: 'Above the canvas'),
    ],
    keywords: ['slider', 'axis', 'timeline'],
  );

  static final List<SettingDef<Object>> all = List.unmodifiable(
    <SettingDef<Object>>[
      textScale, density, regionEdges, tooltipDelay, shortcutHints,
      studyLabel, reduceMotion, followSystemMotion, motionSpeed, hoverMotion,
      smoothScroll, minimumTarget, focusRing, focusWidth, underlineActions,
      readingVerbosity, showGrid, showAxes, staleStyle, zoomStep,
      zoomToPointer, pickRadius, pickHighlight, notationScale, lineNumbers,
      wrap, showWhitespace, tabWidth, editPause, readmeOperators, atRest,
      approximateDecimals, markApproximate, coordinateScale, trailLabels,
      trailNumbers, trailObservations, trailTouched, defaultView, livePreview,
      restoreStudy, notationSide, notationSpan, trailSide, coordinateCorner,
      scrubberEdge,
    ],
  );

  static final Map<String, SettingDef<Object>> byId = Map.unmodifiable({
    for (final setting in all) setting.id: setting,
  });
}

typedef LayoutPreset = ({
  String id,
  String label,
  String description,
  Map<String, Object> values,
});

/// Layouts are data: a preset is only a set of Layout values, like a
/// Blender workspace. Editing any value afterwards makes the layout custom.
const List<LayoutPreset> layoutPresets = [
  (
    id: 'study',
    label: 'Study',
    description: 'Notation left, trail below, coordinate top right',
    values: {
      'layout.notation': 'left',
      'layout.notationSpan': 0.36,
      'layout.trail': 'bottom',
      'layout.coordinate': 'topRight',
      'layout.scrubber': 'bottom',
      'notation.atRest': 'shown',
    },
  ),
  (
    id: 'canvasFirst',
    label: 'Canvas first',
    description: 'The drawing fills the window; notation opens when asked',
    values: {
      'layout.notation': 'right',
      'layout.notationSpan': 0.3,
      'layout.trail': 'bottom',
      'layout.coordinate': 'topLeft',
      'layout.scrubber': 'bottom',
      'notation.atRest': 'collapsed',
    },
  ),
  (
    id: 'notationFirst',
    label: 'Notation first',
    description: 'Half the window for source, trail on the right',
    values: {
      'layout.notation': 'left',
      'layout.notationSpan': 0.5,
      'layout.trail': 'right',
      'layout.coordinate': 'topRight',
      'layout.scrubber': 'bottom',
      'notation.atRest': 'shown',
    },
  ),
  (
    id: 'review',
    label: 'Review',
    description: 'Source below the canvas, trail beside it',
    values: {
      'layout.notation': 'bottom',
      'layout.notationSpan': 0.3,
      'layout.trail': 'left',
      'layout.coordinate': 'topRight',
      'layout.scrubber': 'top',
      'notation.atRest': 'shown',
    },
  ),
];
