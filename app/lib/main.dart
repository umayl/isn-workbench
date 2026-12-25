import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:isn_core/isn_core.dart';

import 'editor/notation_text.dart';
import 'orbit_theme.dart';
import 'region_scroll.dart';
import 'study.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized().ensureSemantics();
  runApp(const WorkbenchApp());
}

class WorkbenchApp extends StatefulWidget {
  const WorkbenchApp({super.key, this.module});

  final String? module;

  @override
  State<WorkbenchApp> createState() => _WorkbenchAppState();
}

class _WorkbenchAppState extends State<WorkbenchApp> {
  final _themes = Future.wait([
    OrbitTheme.load(Brightness.light),
    OrbitTheme.load(Brightness.dark),
  ]);

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _themes,
    builder: (context, snapshot) {
      final themes = snapshot.data;
      return MaterialApp(
        title: 'ISN workbench',
        debugShowCheckedModeBanner: false,
        theme: themes?.first.material,
        darkTheme: themes?.last.material,
        themeMode: ThemeMode.dark,
        home: themes == null
            ? Scaffold(
                body: Center(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      snapshot.hasError
                          ? 'Could not load the workbench theme.'
                          : 'Opening the workbench…',
                    ),
                  ),
                ),
              )
            : Builder(
                builder: (context) => _StudyScreen(
                  module: widget.module,
                  palette: Theme.of(context).brightness == Brightness.dark
                      ? themes.last
                      : themes.first,
                ),
              ),
      );
    },
  );
}

class _StudyScreen extends StatefulWidget {
  const _StudyScreen({required this.palette, this.module});

  final OrbitTheme palette;
  final String? module;

  @override
  State<_StudyScreen> createState() => _StudyScreenState();
}

class _StudyScreenState extends State<_StudyScreen> {
  static const _firstStep = firstTime * stepsPerSecond;
  static const _lastStep = lastTime * stepsPerSecond;
  static const _pageStep = (_lastStep - _firstStep) ~/ 10;

  final _scrubber = FocusNode();
  IsnCore? _core;
  String? _source;
  String? _problem;
  (OrbitReading, String)? _reading;
  int _step = _firstStep;
  int _announcedStep = _firstStep;
  int _request = 0;
  bool _opening = true;
  bool _scrubbing = false;

  OrbitTheme get palette => widget.palette;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open({bool restoreFocus = false}) async {
    final previous = _core;
    setState(() {
      _opening = !restoreFocus;
      _core = null;
      _problem = null;
      _reading = null;
    });
    try {
      await previous?.close();
      if (!mounted) return;
      final source = await rootBundle.loadString(studyAsset);
      if (!mounted) return;
      setState(() => _source = source);
      final core = await IsnCore.open(module: widget.module);
      if (!mounted) {
        await core.close();
        return;
      }
      setState(() => _core = core);
      if (restoreFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _core == core) _scrubber.requestFocus();
        });
      }
      await _read(_step);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _opening = false;
        _problem = 'Could not open the study. $error';
      });
    }
  }

  Future<void> _read(int step) async {
    final core = _core!;
    final source = _source!;
    final ticket = ++_request;
    setState(() {
      _step = step;
      _problem = null;
    });
    try {
      final scene = await core.scene(
        studyRequest(source, 'orbit(height)', step),
      );
      if (!mounted || _request != ticket || scene is Dropped) return;
      final reading = OrbitReading(scene, step);
      final height = await core.respond(studyRequest(source, 'height', step));
      if (!mounted || _request != ticket || height is Dropped) return;
      final value = reading.readHeight(height);
      setState(() {
        _opening = false;
        _reading = (reading, value);
        if (!_scrubbing) _announcedStep = step;
      });
    } on Object catch (error) {
      if (!mounted || _request != ticket) return;
      setState(() {
        _opening = false;
        _reading = null;
        _problem = error is StudyIssue
            ? error.message
            : 'Could not read the VISN scene. $error';
      });
    }
  }

  @override
  void dispose() {
    unawaited(_core?.close());
    _scrubber.dispose();
    super.dispose();
  }

  void _scrubTo(int target) {
    final step = target.clamp(_firstStep, _lastStep);
    if (_core != null && !_opening && step != _step) unawaited(_read(step));
  }

  void _endScrub(double _) {
    _scrubbing = false;
    if (_reading?.$1.step == _step && _announcedStep != _step) {
      setState(() => _announcedStep = _step);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, viewport) {
          final margin = (viewport.maxWidth * 0.04).clamp(16.0, 64.0);
          final compact = viewport.maxHeight < 540;
          final sideBySide =
              viewport.maxWidth - margin * 2 >= 820 &&
              MediaQuery.textScalerOf(context).scale(16) <= 21;
          final showSource = sideBySide || !compact;
          final source = _source;
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: margin,
              vertical: compact ? 10 : 26,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: const Text(
                              'Falling ball',
                              style: TextStyle(
                                fontStyle: FontStyle.italic,
                                fontSize: 23,
                              ),
                            ),
                          ),
                        ),
                        if (!showSource && source != null)
                          TextButton(
                            onPressed: () => _showSource(context, source),
                            child: const Text('ISN source'),
                          ),
                      ],
                    ),
                    SizedBox(height: compact ? 4 : 24),
                    Expanded(
                      child: sideBySide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(flex: 2, child: _instrument()),
                                const SizedBox(width: 44),
                                Expanded(
                                  child: source == null
                                      ? const SizedBox.shrink()
                                      : _notation(source),
                                ),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(flex: 3, child: _instrument()),
                                if (showSource && source != null) ...[
                                  const SizedBox(height: 16),
                                  Expanded(child: _notation(source)),
                                ],
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );

  Widget _instrument() => LayoutBuilder(
    builder: (context, space) => _buildInstrument(context, space),
  );

  Widget _buildInstrument(BuildContext context, BoxConstraints space) {
    final reading = _reading?.$1;
    final time = reading?.time ?? timeAt(_step);
    final width = space.maxWidth;
    final compact = space.maxHeight < 360;
    final textScaler = MediaQuery.textScalerOf(context);
    final inlineValues =
        width >= (compact ? 280 : 420) && textScaler.scale(15) <= 20;
    final caption = TextStyle(color: palette.secondary, fontSize: 16);
    const detailSize = 15.0;
    const detailHeight = 1.35;
    final numeric = TextStyle(
      fontFamily: palette.notationFont,
      fontSize: detailSize,
      height: detailHeight,
    );
    final coordinate = Text(
      time,
      style: TextStyle(
        fontFamily: palette.displayFont,
        fontSize: math
            .min(width * 0.15, space.maxHeight * 0.16)
            .clamp(24.0, 108.0),
        height: 1.04,
      ),
    );
    final details = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: 3 * textScaler.scale(detailSize) * detailHeight + 4,
      ),
      child: reading != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('height  ${_reading!.$2}', style: numeric),
                const SizedBox(height: 4),
                Text('x  ${reading.xLabel}', style: numeric),
                Text('y  ${reading.yLabel}', style: numeric),
              ],
            )
          : _opening
          ? Align(
              alignment: Alignment.centerLeft,
              child: Semantics(
                liveRegion: true,
                child: Text('Opening the study…', style: caption),
              ),
            )
          : const SizedBox.shrink(),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Time, t, in seconds', style: caption),
        if (!inlineValues)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [coordinate, details],
          )
        else
          Row(
            children: [
              SizedBox(
                width: width * (compact ? 0.44 : 0.56),
                child: coordinate,
              ),
              Expanded(child: details),
            ],
          ),
        SizedBox(height: compact ? 4 : 12),
        Text('View: Orbit', style: caption),
        Expanded(
          child: switch (_problem) {
            final message? => RegionScroll(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    liveRegion: true,
                    label: 'Reading unavailable. $message',
                    excludeSemantics: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Reading unavailable',
                          style: TextStyle(
                            decoration: TextDecoration.underline,
                            decorationColor: palette.issue,
                            fontSize: 19,
                          ),
                        ),
                        Text(message, style: caption),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => unawaited(_open(restoreFocus: true)),
                    child: const Text('Retry reading'),
                  ),
                ],
              ),
            ),
            null => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (reading != null)
                  for (final warning in reading.warnings)
                    Semantics(
                      liveRegion: true,
                      child: Text(warning, style: caption),
                    ),
                Expanded(
                  child: SizedBox.expand(
                    child: CustomPaint(
                      painter: _OrbitPlot(palette, reading?.point),
                    ),
                  ),
                ),
              ],
            ),
          },
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('$firstTime s', style: caption),
            Text('$lastTime s', style: caption),
          ],
        ),
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.pageUp): () =>
                _scrubTo(_step + _pageStep),
            const SingleActivator(LogicalKeyboardKey.pageDown): () =>
                _scrubTo(_step - _pageStep),
            const SingleActivator(LogicalKeyboardKey.home): () =>
                _scrubTo(_firstStep),
            const SingleActivator(LogicalKeyboardKey.end): () =>
                _scrubTo(_lastStep),
          },
          child: Slider(
            label: 'Scrub t, in seconds',
            focusNode: _scrubber,
            min: _firstStep.toDouble(),
            max: _lastStep.toDouble(),
            divisions: _lastStep - _firstStep,
            value: _step.toDouble(),
            semanticFormatterCallback: (value) {
              final step = _step == _announcedStep
                  ? value.round()
                  : _announcedStep;
              return '${timeAt(step)} s';
            },
            onChangeStart: (_) => _scrubbing = true,
            onChangeEnd: _endScrub,
            onChanged: _core == null || _opening
                ? null
                : (value) => _scrubTo(value.round()),
          ),
        ),
      ],
    );
  }

  void _showSource(BuildContext context, String source) {
    unawaited(
      showDialog<void>(
        context: context,
        animationStyle: AnimationStyle.noAnimation,
        builder: (context) => Dialog(
          child: SizedBox(
            width: 480,
            height: MediaQuery.sizeOf(context).height * 0.7,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _notation(source)),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _notation(String source) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        header: true,
        child: Text(
          'ISN source',
          style: TextStyle(color: palette.secondary, fontSize: 16),
        ),
      ),
      const SizedBox(height: 10),
      Expanded(
        child: RegionScroll(
          child: SelectionArea(
            child: Text.rich(
              notationSpan(source),
              style: TextStyle(
                color: palette.notation,
                fontFamily: palette.notationFont,
                fontSize: palette.notationSize,
                height: palette.notationHeight,
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

class _OrbitPlot extends CustomPainter {
  const _OrbitPlot(this.palette, this.point);

  static const _markRadius = 5.0;

  final OrbitTheme palette;
  final Offset? point;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final halfSide = math.max(
      0.0,
      math.min(size.width, size.height) / 2 -
          _markRadius -
          palette.hairline / 2,
    );
    final scale = halfSide / viewExtent;
    Offset project(Offset point) =>
        center + Offset(point.dx * scale, -point.dy * scale);

    final grid = Paint()..color = palette.grid;
    for (var x = -viewExtent; x <= viewExtent; x += baselineRadius) {
      for (var y = -viewExtent; y <= viewExtent; y += baselineRadius) {
        canvas.drawCircle(project(Offset(x, y)), palette.gridRadius, grid);
      }
    }
    final axis = Paint()
      ..color = palette.floor
      ..strokeWidth = palette.hairline;
    canvas.drawLine(
      center - Offset(halfSide, 0),
      center + Offset(halfSide, 0),
      axis,
    );
    canvas.drawLine(
      center - Offset(0, halfSide),
      center + Offset(0, halfSide),
      axis,
    );
    if (point case final position?) {
      canvas.drawCircle(
        project(position),
        _markRadius,
        Paint()..color = palette.dot,
      );
    }
  }

  @override
  bool shouldRepaint(_OrbitPlot oldDelegate) =>
      oldDelegate.point != point || oldDelegate.palette != palette;
}
