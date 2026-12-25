import '../contracts/workbench.dart';

const fallingBallSource = '''g: 9.8

height() {
    [0ₜ ⇒ 1ₜ] : 4.9 - g·t²/2,
    [1ₜ ⇒ 3ₜ] : bounce(1ₜ, 4.9),
    [3ₜ] : 0,
}

bounce(xₜ, v) {
    [xₜ ⇒ xₜ + (2·v/g)ₜ] : v·(t - x) - g·(t - x)²/2,
    [xₜ + (2·v/g)ₜ ⇒] : bounce(xₜ + (2·v/g)ₜ, v/2),
}

seen() {
    [0ₜ ⇒ 1.5ₜ] : height(t),
    [2ₜ ⇒ 3ₜ] : height(t),
}
''';

const orbitView = (
  id: 'orbit',
  label: 'View: ◠ Orbit',
  query: 'orbit(height, orbit_radius)',
  source: '''
orbit_pi: 3.141592653589793
orbit_radius: 12
orbit_lane: 2
orbit_angle: orbit_pi/8 + (3·orbit_pi/4)·t/3
orbit_floor() { [⇒] : 0, }

orbit(f, r) {
    [⇒] : {
        mark: dot,
        x: -(r + f(t))·cos(orbit_angle),
        y: (r + f(t))·sin(orbit_angle),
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
  query: 'lanes(height, 0)',
  source: '''
lanes_floor() { [⇒] : 0, }

lanes(f, offset) {
    [⇒] : {
        mark: dot,
        x: t,
        y: f(t) + offset,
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
