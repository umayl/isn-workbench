import '../contracts/workbench.dart';

const fallingBallSource = '''g: 9.8

height(position) {
    [0ₜ ⇒ 1ₜ] : 4.9 - g·position²/2,
    [1ₜ ⇒ 3ₜ] : bounce(1ₜ, 4.9, position),
    [3ₜ] : 0,
}

bounce(xₜ, v, position) {
    [xₜ ⇒ xₜ + (2·v/g)ₜ] : v·(position - x) - g·(position - x)²/2,
    [xₜ + (2·v/g)ₜ ⇒] : bounce(xₜ + (2·v/g)ₜ, v/2, position),
}

seen(position) {
    [0ₜ ⇒ 1.5ₜ] : height(position),
    [2ₜ ⇒ 3ₜ] : height(position),
}
''';

const orbitView = (
  id: 'orbit',
  label: 'View: ◠ Orbit',
  query: 'orbit(orbit_radius, {coordinate})',
  source: '''
orbit_pi: 3.141592653589793
orbit_radius: 12
orbit_lane: 2
orbit(r, position) {
    [⇒] : {
        mark: dot,
        x: -(r + height(position))·cos(orbit_pi/8 + (3·orbit_pi/4)·position/3),
        y: (r + height(position))·sin(orbit_pi/8 + (3·orbit_pi/4)·position/3),
    },
}
orbit_floor_view(r, position) {
    [⇒] : {
        mark: dot,
        x: -r·cos(orbit_pi/8 + (3·orbit_pi/4)·position/3),
        y: r·sin(orbit_pi/8 + (3·orbit_pi/4)·position/3),
    },
}
''',
  origin: null,
  spread: null,
  acceptedBindings: null,
);

const lanesView = (
  id: 'lanes',
  label: 'View: Lanes',
  query: 'lanes(0, {coordinate})',
  source: '''
lanes(offset, position) {
    [⇒] : {
        mark: dot,
        x: position,
        y: height(position) + offset,
    },
}
lanes_floor_view(offset, position) {
    [⇒] : {
        mark: dot,
        x: position,
        y: offset,
    },
}
''',
  origin: null,
  spread: null,
  acceptedBindings: null,
);

const builtInViews = <ViewState>[orbitView, lanesView];

const initialStudy = (
  model: (
    study: 'falling-ball',
    id: 1,
    source: fallingBallSource,
    inputs: <String, String>{},
    imports: <ImportArtifact>[],
  ),
  view: orbitView,
  coordinate: (key: '2.25', display: '2.25', number: 2.25),
);

// This bounded study writes its endpoints. Do not assume the same range for
// an imported study or for an edit to the two entries that establish it.
bool knownStudyRange(String source) =>
    source.contains('[0ₜ ⇒ 1ₜ]') &&
    source.contains('[1ₜ ⇒ 3ₜ]') &&
    source.contains('[3ₜ]');
