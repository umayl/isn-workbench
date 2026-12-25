/// The §78 export: one token source (the built-in light and dark themes)
/// feeding the site through an explicit site-role mapping. Only shared roles
/// and the declared site-only tokens leave the workbench; community and
/// custom themes never reach this code path.
library;

import '../contracts/workbench.dart';
import 'theme_document.dart';

/// Resolved shared tokens for one built-in scheme.
SharedSchemeTokens sharedSchemeTokens(ThemeDocument theme) {
  Map<String, String> group(String name) => {
    for (final spec in themeSchema)
      if (spec.path.startsWith('global.$name.') &&
          spec.sharing == Sharing.shared)
        spec.path.substring('global.$name.'.length): theme
            .colour(spec.path)
            .hex,
  };
  return (
    surface: group('surface'),
    ink: group('ink'),
    meaning: group('meaning'),
    hairline: theme.number('global.line.hair'),
    notationFace: theme.font('global.font.notation'),
    motion: {
      for (final name in motionNames)
        if (sharedMotion.contains(name)) name: theme.motion(name).toJson(),
      'reduced': {
        'mode': theme.defaultReduced.mode.name,
        'duration': theme.defaultReduced.duration,
      },
    },
  );
}

/// The contract's `tokens.json` shape: `version` and `schemes.light|dark`.
Map<String, Object?> contractTokens(ThemeDocument light, ThemeDocument dark) {
  Map<String, Object?> scheme(ThemeDocument theme) {
    final shared = sharedSchemeTokens(theme);
    return {
      'surface': shared.surface,
      'ink': shared.ink,
      'meaning': shared.meaning,
      'hairline': shared.hairline,
      'notationFace': shared.notationFace,
      'motion': shared.motion,
    };
  }

  return {
    'version': 1,
    'schemes': {'light': scheme(light), 'dark': scheme(dark)},
  };
}

typedef SiteRole = ({String role, String token, Sharing sharing});

/// Site CSS role → theme token. This is the explicit, tested mapping §78
/// asks for; the site may not read any token that is not listed here.
const List<SiteRole> siteRoles = [
  (role: 'surface-ground', token: 'global.surface.ground', sharing: Sharing.shared),
  (role: 'surface-raised', token: 'global.surface.raised', sharing: Sharing.shared),
  (role: 'surface-sunk', token: 'global.surface.sunk', sharing: Sharing.shared),
  (role: 'ink-1', token: 'global.ink.1', sharing: Sharing.shared),
  (role: 'ink-2', token: 'global.ink.2', sharing: Sharing.shared),
  (role: 'ink-3', token: 'global.ink.3', sharing: Sharing.shared),
  (role: 'ink-4', token: 'global.ink.4', sharing: Sharing.shared),
  (role: 'ink-5', token: 'global.ink.5', sharing: Sharing.shared),
  (role: 'line-hair', token: 'global.line.hair', sharing: Sharing.shared),
  (role: 'line-fine', token: 'global.line.fine', sharing: Sharing.shared),
  (role: 'line-mean', token: 'global.line.mean', sharing: Sharing.shared),
  (role: 'line-cursor', token: 'global.line.cursor', sharing: Sharing.shared),
  (role: 'meaning-current', token: 'global.meaning.current', sharing: Sharing.shared),
  (role: 'meaning-current-wash', token: 'global.meaning.currentWash', sharing: Sharing.shared),
  (role: 'meaning-current-ink', token: 'global.meaning.currentInk', sharing: Sharing.shared),
  (role: 'meaning-gap', token: 'global.meaning.gap', sharing: Sharing.shared),
  (role: 'meaning-gap-ink', token: 'global.meaning.gapInk', sharing: Sharing.shared),
  (role: 'meaning-error', token: 'global.meaning.error', sharing: Sharing.shared),
  (role: 'meaning-warning', token: 'global.meaning.warning', sharing: Sharing.shared),
  (role: 'radius-card', token: 'global.radius.card', sharing: Sharing.shared),
  (role: 'radius-node', token: 'global.radius.node', sharing: Sharing.shared),
  (role: 'font-notation', token: 'global.font.notation', sharing: Sharing.shared),
  (role: 'font-ui', token: 'site.font.ui', sharing: Sharing.siteOnly),
  (role: 'font-display', token: 'site.font.display', sharing: Sharing.siteOnly),
  (role: 'font-caption', token: 'site.font.caption', sharing: Sharing.siteOnly),
  (role: 'link', token: 'site.link', sharing: Sharing.siteOnly),
  (role: 'link-underline', token: 'site.linkUnderline', sharing: Sharing.siteOnly),
  (role: 'link-hover', token: 'site.linkHover', sharing: Sharing.siteOnly),
  (role: 'code-ground', token: 'site.codeGround', sharing: Sharing.siteOnly),
  (role: 'code-ink', token: 'site.codeInk', sharing: Sharing.siteOnly),
  (role: 'selection', token: 'site.selection', sharing: Sharing.siteOnly),
  (role: 'focus', token: 'site.focus', sharing: Sharing.siteOnly),
];

/// Bundled family names as the site's CSS names them.
const cssFamilies = {
  'VictorMono': 'Victor Mono',
  'Newsreader': 'Newsreader',
  'BodoniModa': 'Bodoni Moda',
};

const _fontStacks = {
  'Instrument Sans':
      '"Instrument Sans","Instrument Sans fallback",system-ui,sans-serif',
  'Instrument Sans Display':
      '"Instrument Sans Display","Instrument Sans Display fallback",'
      'system-ui,sans-serif',
  'Victor Mono': '"Victor Mono",ui-monospace,monospace',
};

String _kebab(String name) =>
    name.replaceAllMapped(RegExp('[A-Z]'), (m) => '-${m[0]!.toLowerCase()}');

Object _siteValue(ThemeDocument theme, String token) {
  final spec = themeSchemaByPath[token]!;
  return switch (spec.kind) {
    TokenKind.colour => theme.colour(token).hex,
    TokenKind.number => theme.number(token),
    TokenKind.font => cssFamilies[theme.font(token)] ?? theme.font(token),
    TokenKind.motion => throw StateError('motion is not a site role'),
  };
}

/// Sets `object[a][b]` for token `prefix.a.b`, creating maps as needed.
void _put(Map<String, Object?> into, List<String> keys, Object value) {
  var node = into;
  for (final key in keys.take(keys.length - 1)) {
    node = (node[key] ??= <String, Object?>{}) as Map<String, Object?>;
  }
  node[keys.last] = value;
}

/// The site's `tokens/theme.json` shape: `themes.light|dark`, `motion`,
/// `share` and the `site` role map. Paths in `site` are relative to a theme.
Map<String, Object?> siteThemeJson(ThemeDocument light, ThemeDocument dark) {
  String sitePath(String token) => token.startsWith('global.')
      ? token.substring('global.'.length)
      : token.substring('site.'.length);

  Map<String, Object?> theme(ThemeDocument doc) {
    final out = <String, Object?>{'name': doc.name};
    for (final (role: _, :token, sharing: _) in siteRoles) {
      _put(out, sitePath(token).split('.'), _siteValue(doc, token));
    }
    return out;
  }

  final reduced = light.defaultReduced;
  return {
    'about':
        'Generated by isn-workbench app/tool/export_theme_tokens.dart from '
        'the built-in themes assets/theme/b-light.json and b-dark.json (the '
        'one token source, design record 78). Edit those files, not this '
        'one. `share` marks each token group shared (the workbench uses it '
        'too) or site (exported for the site only). `site` maps the site\'s '
        'CSS roles to tokens. Light is the site default; dark is only for '
        'the later opt-in link and is never chosen by the operating '
        'system. Imported and custom workbench themes are never exported.',
    'themes': {'light': theme(light), 'dark': theme(dark)},
    'motion': {
      for (final name in motionNames)
        if (sharedMotion.contains(name))
          name: {
            'duration': light.motion(name).duration,
            'curve': light.motion(name).curve.css,
            'reduced': {
              'mode': light.motion(name).reduced.mode.name,
              'duration': light.motion(name).durationFor(reduce: true),
            },
          },
      'reduced': {'mode': reduced.mode.name, 'duration': reduced.duration},
    },
    'share': {
      for (final (role: _, :token, :sharing) in siteRoles)
        sitePath(token): sharing == Sharing.shared ? 'shared' : 'site',
      'motion': 'shared',
    },
    'site': {
      // The site's own build defines --font-notation with its @font-face
      // stack; mapping it here would make that variable refer to itself.
      for (final (:role, :token, sharing: _) in siteRoles)
        if (role != 'font-notation') role: sitePath(token),
    },
  };
}

const cssBegin = '/* BEGIN isn shared tokens v1:';
const cssEnd = '/* END isn shared tokens */';

/// A delimited CSS block for the site: light on `:root`, dark only under an
/// explicit attribute (no `prefers-color-scheme`), reduced motion from the
/// same tokens. Each declaration says whether it is shared or site-only.
String siteCssBlock(ThemeDocument light, ThemeDocument dark) {
  String declarations(ThemeDocument doc) => [
    for (final (:role, :token, :sharing) in siteRoles)
      '  --$role: ${_css(role, _siteValue(doc, token))}; '
          '/* ${sharing == Sharing.shared ? 'shared' : 'site-only'}: $token */',
  ].join('\n');

  final motion = <String>[];
  final reduced = <String>[];
  for (final name in motionNames.where(sharedMotion.contains)) {
    final spec = light.motion(name);
    final darkSpec = dark.motion(name);
    if (spec.toJson().toString() != darkSpec.toJson().toString()) {
      throw StateError('motion.$name differs between light and dark');
    }
    final key = _kebab(name);
    motion
      ..add('  --motion-$key-duration: ${spec.duration}ms; /* shared: motion.$name */')
      ..add('  --motion-$key-curve: ${spec.curve.css}; /* shared: motion.$name */');
    reduced.add(
      '    --motion-$key-duration: ${spec.durationFor(reduce: true)}ms; '
      '/* shared: motion.$name.reduced (${spec.reduced.mode.name}) */',
    );
  }
  final fallback = light.defaultReduced;
  motion.add(
    '  --motion-reduced-duration: ${fallback.duration}ms; '
    '/* shared: motion.reduced */',
  );
  return [
    '$cssBegin generated by isn-workbench app/tool/export_theme_tokens.dart '
        'from assets/theme/b-light.json and b-dark.json (design record 78). '
        'Edit those files, not this block. */',
    ':root {\n  color-scheme: light;\n${declarations(light)}\n${motion.join('\n')}\n}',
    ':root[data-theme="dark"], [data-scheme="dark"] {\n  color-scheme: dark;\n'
        '${declarations(dark)}\n}',
    '@media (prefers-reduced-motion: reduce) {\n  :root {\n'
        '${reduced.join('\n')}\n  }\n}',
    cssEnd,
  ].join('\n');
}

String _css(String role, Object value) {
  if (role.startsWith('line-') || role.startsWith('radius-')) return '${value}px';
  if (role.startsWith('font-')) {
    return _fontStacks[value] ?? '"$value"';
  }
  return value.toString().toLowerCase();
}

/// Replaces the delimited block in [existing], or appends it when absent.
String replaceCssBlock(String existing, String block) {
  final start = existing.indexOf(cssBegin);
  if (start < 0) {
    final separator = existing.isEmpty || existing.endsWith('\n') ? '' : '\n';
    return '$existing$separator$block\n';
  }
  final endMarker = existing.indexOf(cssEnd, start);
  if (endMarker < 0) {
    throw const FormatException('The CSS has a BEGIN marker but no END marker.');
  }
  return existing.replaceRange(start, endMarker + cssEnd.length, block);
}
