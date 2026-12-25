/// The role-based theme schema: every token a theme may set, the region it
/// belongs to, how it is checked and whether the site shares it (§78).
library;

enum TokenKind { colour, number, font, motion }

/// What a colour token draws, which sets its contrast requirement.
enum ColourUse {
  /// Body or label text: WCAG AA 4.5:1.
  text(4.5, 'Text'),

  /// Display-size text (the coordinate): WCAG AA large text 3:1.
  largeText(3.0, 'Large text'),

  /// A mark, control boundary or state needed to understand content: 3:1.
  graphic(3.0, 'Graphic'),

  /// A surface other tokens are checked against.
  surface(0, 'Surface'),

  /// A translucent wash laid over a surface; checked through its text.
  overlay(0, 'Overlay'),

  /// Structure that repeats information carried elsewhere; not checked.
  decorative(0, 'Decorative');

  const ColourUse(this.minimum, this.label);

  final double minimum;
  final String label;
}

/// Whether the token reaches the site through the §78 export.
enum Sharing {
  /// Generated into the site CSS from the built-in theme.
  shared,

  /// Exported for the site only; the workbench never reads it.
  siteOnly,

  /// The workbench's own skin, density or fonts; never exported.
  workbench,
}

enum ThemeRegion {
  global('Global', 'Surfaces, ink, meaning, lines and faces every region reads'),
  canvas('Canvas', 'The VISN drawing: grid, curves, marks, gaps'),
  notation('Notation', 'The ISN source editor'),
  coordinate('Coordinate', 'The large current coordinate and its label'),
  scrubber('Scrubber', 'The axis slider'),
  trail('Trail', 'The returnable record of decisions'),
  context('Context menus', 'Right-click and Edit ▾ menus'),
  chrome('Interface', 'Settings, panels, controls and focus'),
  motion('Motion', 'Durations, curves and reduced-motion substitutes'),
  site('Site only', 'Exported to isn-lang.org; never used by the workbench');

  const ThemeRegion(this.label, this.description);

  final String label;
  final String description;
}

final class TokenSpec {
  const TokenSpec(
    this.path,
    this.kind,
    this.label, {
    required this.region,
    this.description = '',
    this.use,
    this.on = const [],
    this.sharing = Sharing.workbench,
    this.min,
    this.max,
    this.unit,
  });

  /// Dotted path in the theme document, e.g. `global.ink.3`.
  final String path;
  final TokenKind kind;
  final String label;
  final ThemeRegion region;
  final String description;
  final ColourUse? use;

  /// Backgrounds to check against. Each is a token path or `top over base`.
  final List<String> on;
  final Sharing sharing;
  final double? min;
  final double? max;
  final String? unit;
}

const _surfaces = [
  'global.surface.ground',
  'global.surface.raised',
  'global.surface.sunk',
];
const _canvas = ['global.surface.ground'];
const _notation = ['global.surface.ground', 'global.surface.sunk'];
const _context = ['regions.context.surface'];
const _chrome = [
  'regions.chrome.surface',
  'regions.chrome.panel',
  'regions.chrome.control',
  'regions.chrome.selected over regions.chrome.panel',
  'regions.chrome.hover over regions.chrome.surface',
];
const _wash = ['global.meaning.currentWash'];

TokenSpec _c(
  String path,
  String label,
  ThemeRegion region,
  ColourUse use, {
  List<String> on = const [],
  Sharing sharing = Sharing.workbench,
  String description = '',
}) => TokenSpec(
  path,
  TokenKind.colour,
  label,
  region: region,
  use: use,
  on: on,
  sharing: sharing,
  description: description,
);

TokenSpec _n(
  String path,
  String label,
  ThemeRegion region,
  double min,
  double max, {
  String? unit,
  Sharing sharing = Sharing.workbench,
  String description = '',
}) => TokenSpec(
  path,
  TokenKind.number,
  label,
  region: region,
  min: min,
  max: max,
  unit: unit,
  sharing: sharing,
  description: description,
);

TokenSpec _f(
  String path,
  String label,
  ThemeRegion region, {
  Sharing sharing = Sharing.workbench,
  String description = '',
}) => TokenSpec(
  path,
  TokenKind.font,
  label,
  region: region,
  sharing: sharing,
  description: description,
);

const _g = ThemeRegion.global;
const _s = Sharing.shared;

/// Font families bundled with the workbench. Themes are data only and may
/// not fetch fonts (§75 E).
const bundledFonts = ['Newsreader', 'BodoniModa', 'VictorMono'];

/// Every motion token name a theme carries.
const motionNames = [
  'glide',
  'valueMorph',
  'trailReturn',
  'rewrite',
  'branchGrow',
  'downstream',
  'menuUnfold',
  'hitPulse',
  'panelSwap',
  'disclose',
  'hover',
];

const motionDescriptions = <String, String>{
  'glide': 'Spring for the playhead, selection bar and moving focus',
  'valueMorph': 'A reading changing to its new value',
  'trailReturn': 'Returning to a trail node',
  'rewrite': 'Source text rewritten by an edit or solver',
  'branchGrow': 'A new branch growing on the trail',
  'downstream': 'Stale marks resolving after a valid edit',
  'menuUnfold': 'Context and Edit menus opening',
  'hitPulse': 'Acknowledging a pick on the canvas',
  'panelSwap': 'Changing Settings section or search results',
  'disclose': 'Opening and closing a group',
  'hover': 'Pointer highlight on rows and controls',
};

/// Motion tokens the site shares. The rest are workbench-only interactions.
const sharedMotion = {
  'valueMorph',
  'menuUnfold',
  'hitPulse',
  'rewrite',
  'trailReturn',
};

final List<TokenSpec> themeSchema = List.unmodifiable(<TokenSpec>[
  _c('global.surface.ground', 'Ground', _g, ColourUse.surface, sharing: _s,
      description: 'The page every region sits on'),
  _c('global.surface.raised', 'Raised', _g, ColourUse.surface, sharing: _s,
      description: 'Menus, cards and the light context surface'),
  _c('global.surface.sunk', 'Sunk', _g, ColourUse.surface, sharing: _s,
      description: 'Wells: code, the Settings sidebar'),
  _c('global.ink.1', 'Ink 1 · primary', _g, ColourUse.text, on: _surfaces,
      sharing: _s, description: 'Names, values, the current state'),
  _c('global.ink.2', 'Ink 2 · secondary', _g, ColourUse.text, on: _surfaces,
      sharing: _s, description: 'Body notation, labels with weight'),
  _c('global.ink.3', 'Ink 3 · tertiary', _g, ColourUse.text, on: _surfaces,
      sharing: _s, description: 'Captions, units, punctuation; still AA'),
  _c('global.ink.4', 'Ink 4 · structure', _g, ColourUse.decorative,
      sharing: _s, description: 'Axes, rules, trail lines; never text'),
  _c('global.ink.5', 'Ink 5 · faint', _g, ColourUse.decorative, sharing: _s,
      description: 'Grid and the quietest field; never text'),
  _c('global.meaning.current', 'Current', _g, ColourUse.graphic,
      on: _surfaces, sharing: _s,
      description: 'Current coordinate, cursor and winning line as marks'),
  _c('global.meaning.currentWash', 'Current wash', _g, ColourUse.surface,
      sharing: _s, description: 'A tint behind the current item'),
  _c('global.meaning.currentInk', 'Current as text', _g, ColourUse.text,
      on: [..._surfaces, ..._wash], sharing: _s),
  _c('global.meaning.gap', 'Gap', _g, ColourUse.graphic, on: _surfaces,
      sharing: _s, description: 'Hatching where a stream has no value'),
  _c('global.meaning.gapInk', 'Gap as text', _g, ColourUse.text,
      on: _surfaces, sharing: _s),
  _c('global.meaning.error', 'Error', _g, ColourUse.text, on: _surfaces,
      sharing: _s, description: 'Diagnostics, underlines and their text'),
  _c('global.meaning.warning', 'Warning', _g, ColourUse.graphic,
      on: _surfaces, sharing: _s, description: 'Warning underlines'),
  _c('global.meaning.hint', 'Hint', _g, ColourUse.text, on: _surfaces,
      sharing: _s),
  _n('global.line.hair', 'Hairline', _g, 0.25, 4, unit: 'px', sharing: _s,
      description: 'Rules, axes and control edges'),
  _n('global.line.fine', 'Fine line', _g, 0.25, 4, unit: 'px', sharing: _s),
  _n('global.line.mean', 'Mean line', _g, 0.25, 6, unit: 'px', sharing: _s,
      description: 'Curves and emphasised strokes'),
  _n('global.line.cursor', 'Cursor', _g, 0.5, 6, unit: 'px', sharing: _s),
  _n('global.glass.amount', 'Glass amount', _g, 0, 1),
  _n('global.glass.blur', 'Glass blur', _g, 0, 40, unit: 'px'),
  _n('global.radius.card', 'Card radius', _g, 0, 24, unit: 'px', sharing: _s),
  _n('global.radius.node', 'Node radius', _g, 0, 24, unit: 'px', sharing: _s),
  _n('global.radius.control', 'Control radius', _g, 0, 24, unit: 'px'),
  _f('global.font.ui', 'Interface face', _g),
  _f('global.font.display', 'Display face', _g,
      description: 'Titles and the large coordinate'),
  _f('global.font.notation', 'Notation face', _g, sharing: _s,
      description: 'ISN source, readings and numbers'),
  _f('global.font.caption', 'Caption face', _g),
  // Canvas.
  _c('regions.canvas.dot', 'Grid dot', ThemeRegion.canvas,
      ColourUse.decorative),
  _c('regions.canvas.dotMajor', 'Major grid dot', ThemeRegion.canvas,
      ColourUse.decorative),
  _n('regions.canvas.dotRadius', 'Grid dot radius', ThemeRegion.canvas, 0, 4,
      unit: 'px'),
  _n('regions.canvas.dotStep', 'Grid density', ThemeRegion.canvas, 0.1, 4),
  _c('regions.canvas.curve', 'Curve', ThemeRegion.canvas, ColourUse.graphic,
      on: _canvas),
  _c('regions.canvas.curveWin', 'Winning curve', ThemeRegion.canvas,
      ColourUse.graphic, on: _canvas),
  _c('regions.canvas.curveGhost', 'Ghost curve', ThemeRegion.canvas,
      ColourUse.graphic, on: _canvas,
      description: 'A path drawn for comparison'),
  _c('regions.canvas.scopeEdge', 'Scope edge', ThemeRegion.canvas,
      ColourUse.decorative),
  _c('regions.canvas.hatch', 'Hatch', ThemeRegion.canvas,
      ColourUse.decorative),
  _c('regions.canvas.hatchGap', 'Gap hatch', ThemeRegion.canvas,
      ColourUse.graphic, on: _canvas),
  _n('regions.canvas.hatchSpacing', 'Hatch spacing', ThemeRegion.canvas, 2,
      24, unit: 'px'),
  _c('regions.canvas.floor', 'Axes', ThemeRegion.canvas, ColourUse.decorative,
      description: 'Positions are also read out as numbers'),
  _c('regions.canvas.label', 'Axis label', ThemeRegion.canvas, ColourUse.text,
      on: _canvas),
  _c('regions.canvas.ball', 'Mark', ThemeRegion.canvas, ColourUse.graphic,
      on: _canvas, description: 'Theme foreground for an absent fill (§69)'),
  _n('regions.canvas.recede', 'Recede', ThemeRegion.canvas, 0, 1,
      description: 'Opacity of marks behind the focus plane'),
  // Notation.
  for (final (key, label) in [
    ('ink', 'Text'),
    ('name', 'Names'),
    ('key', 'Keys'),
    ('number', 'Numbers'),
    ('punct', 'Punctuation'),
    ('gutter', 'Line numbers'),
    ('dim', 'Dimmed source'),
    ('lit', 'Lit source'),
    ('rewrite', 'Rewritten source'),
  ])
    _c('regions.notation.$key', label, ThemeRegion.notation, ColourUse.text,
        on: _notation),
  _n('regions.notation.size', 'Size', ThemeRegion.notation, 9, 28,
      unit: 'px'),
  _n('regions.notation.lineHeight', 'Line height', ThemeRegion.notation, 1,
      3),
  _c('regions.notation.selection', 'Selection', ThemeRegion.notation,
      ColourUse.overlay),
  // Coordinate.
  _c('regions.coordinate.ink', 'Coordinate', ThemeRegion.coordinate,
      ColourUse.largeText, on: _canvas),
  _c('regions.coordinate.label', 'Axis name', ThemeRegion.coordinate,
      ColourUse.text, on: _canvas),
  _n('regions.coordinate.size', 'Maximum size', ThemeRegion.coordinate, 24,
      320, unit: 'px'),
  _n('regions.coordinate.weight', 'Weight', ThemeRegion.coordinate, 100, 900),
  _c('regions.coordinate.rule', 'Rule', ThemeRegion.coordinate,
      ColourUse.decorative),
  // Scrubber.
  _c('regions.scrubber.track', 'Track (played)', ThemeRegion.scrubber,
      ColourUse.graphic, on: _canvas),
  _c('regions.scrubber.trackRest', 'Track (ahead)', ThemeRegion.scrubber,
      ColourUse.graphic, on: _canvas),
  _c('regions.scrubber.thumb', 'Thumb', ThemeRegion.scrubber,
      ColourUse.graphic, on: _canvas),
  _c('regions.scrubber.focus', 'Focus ring', ThemeRegion.scrubber,
      ColourUse.graphic, on: _canvas),
  // Trail.
  _c('regions.trail.line', 'Line', ThemeRegion.trail, ColourUse.decorative,
      description: 'Parent links; nodes carry the meaning'),
  _c('regions.trail.node', 'Node', ThemeRegion.trail, ColourUse.graphic,
      on: _canvas),
  _c('regions.trail.nodeLit', 'Current node', ThemeRegion.trail,
      ColourUse.graphic, on: _canvas),
  _c('regions.trail.nodeDim', 'Reverted node', ThemeRegion.trail,
      ColourUse.graphic, on: _canvas),
  _c('regions.trail.ring', 'Cursor ring', ThemeRegion.trail,
      ColourUse.graphic, on: _canvas),
  _c('regions.trail.label', 'Label', ThemeRegion.trail, ColourUse.text,
      on: _canvas),
  _c('regions.trail.number', 'Revision number', ThemeRegion.trail,
      ColourUse.text, on: _canvas),
  _c('regions.trail.provenance', 'Provenance', ThemeRegion.trail,
      ColourUse.text, on: _canvas),
  _c('regions.trail.branch', 'Branch', ThemeRegion.trail, ColourUse.graphic,
      on: _canvas),
  // Context menus.
  _c('regions.context.surface', 'Surface', ThemeRegion.context,
      ColourUse.surface),
  _c('regions.context.edge', 'Edge', ThemeRegion.context, ColourUse.graphic,
      on: _canvas, description: 'Separates the menu from the canvas'),
  _c('regions.context.title', 'Title', ThemeRegion.context, ColourUse.text,
      on: _context),
  _c('regions.context.label', 'Label', ThemeRegion.context, ColourUse.text,
      on: _context),
  _c('regions.context.value', 'Value', ThemeRegion.context, ColourUse.text,
      on: _context),
  _c('regions.context.leader', 'Leader', ThemeRegion.context,
      ColourUse.decorative),
  _n('regions.context.scrim', 'Scrim', ThemeRegion.context, 0, 0.6),
  _n('regions.context.glass', 'Glass', ThemeRegion.context, 0, 1),
  // Interface chrome.
  _c('regions.chrome.surface', 'Sidebar', ThemeRegion.chrome,
      ColourUse.surface),
  _c('regions.chrome.panel', 'Panel', ThemeRegion.chrome, ColourUse.surface),
  _c('regions.chrome.edge', 'Region edge', ThemeRegion.chrome,
      ColourUse.decorative),
  _c('regions.chrome.hover', 'Hover', ThemeRegion.chrome, ColourUse.overlay),
  _c('regions.chrome.selected', 'Selected', ThemeRegion.chrome,
      ColourUse.overlay),
  _c('regions.chrome.text', 'Text', ThemeRegion.chrome, ColourUse.text,
      on: _chrome),
  _c('regions.chrome.label', 'Label', ThemeRegion.chrome, ColourUse.text,
      on: _chrome),
  _c('regions.chrome.description', 'Description', ThemeRegion.chrome,
      ColourUse.text, on: _chrome),
  _c('regions.chrome.control', 'Control', ThemeRegion.chrome,
      ColourUse.surface),
  _c('regions.chrome.controlEdge', 'Control edge', ThemeRegion.chrome,
      ColourUse.graphic,
      on: ['regions.chrome.panel', 'regions.chrome.surface']),
  _c('regions.chrome.controlFill', 'Control fill', ThemeRegion.chrome,
      ColourUse.overlay),
  _c('regions.chrome.focus', 'Focus ring', ThemeRegion.chrome,
      ColourUse.graphic,
      on: ['regions.chrome.panel', 'regions.chrome.surface']),
  _c('regions.chrome.modified', 'Modified marker', ThemeRegion.chrome,
      ColourUse.graphic, on: ['regions.chrome.panel']),
  _n('regions.chrome.density', 'Density', ThemeRegion.chrome, 0.75, 1.5,
      description: 'Row height multiplier'),
  // Site only (§78).
  _f('site.font.ui', 'Site text face', ThemeRegion.site,
      sharing: Sharing.siteOnly),
  _f('site.font.display', 'Site display face', ThemeRegion.site,
      sharing: Sharing.siteOnly),
  _f('site.font.caption', 'Site caption face', ThemeRegion.site,
      sharing: Sharing.siteOnly),
  _c('site.link', 'Link', ThemeRegion.site, ColourUse.text, on: _surfaces,
      sharing: Sharing.siteOnly),
  _c('site.linkUnderline', 'Link underline', ThemeRegion.site,
      ColourUse.graphic, on: _surfaces, sharing: Sharing.siteOnly),
  _c('site.linkHover', 'Link hover', ThemeRegion.site, ColourUse.text,
      on: _surfaces, sharing: Sharing.siteOnly),
  _c('site.codeGround', 'Code ground', ThemeRegion.site, ColourUse.surface,
      sharing: Sharing.siteOnly),
  _c('site.codeInk', 'Code ink', ThemeRegion.site, ColourUse.text,
      on: ['site.codeGround'], sharing: Sharing.siteOnly),
  _c('site.selection', 'Selection', ThemeRegion.site, ColourUse.overlay,
      sharing: Sharing.siteOnly),
  _c('site.focus', 'Focus ring', ThemeRegion.site, ColourUse.graphic,
      on: _surfaces, sharing: Sharing.siteOnly),
  for (final name in motionNames)
    TokenSpec(
      'motion.$name',
      TokenKind.motion,
      name,
      region: ThemeRegion.motion,
      description: motionDescriptions[name] ?? '',
      sharing: sharedMotion.contains(name) ? Sharing.shared : Sharing.workbench,
    ),
]);

final Map<String, TokenSpec> themeSchemaByPath = Map.unmodifiable({
  for (final spec in themeSchema) spec.path: spec,
});
