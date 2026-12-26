import 'dart:convert';

import '../contracts/workbench.dart';
import '../trail/trail_graph.dart';
import 'site_example_stub.dart'
    if (dart.library.js_interop) 'site_example_web.dart'
    as platform;

void configureSiteHistory() => platform.configureHistory();

final class ExampleLink {
  const ExampleLink({
    required this.snapshot,
    required this.coordinate,
    required this.view,
    required this.bindings,
    required this.returnUrl,
  });

  static ExampleLink? fromUri(Uri uri) {
    final raw = uri.queryParameters;
    if (!raw.containsKey('snapshot')) return null;
    Uri sameOrigin(String? relative) {
      if (relative == null ||
          !relative.startsWith('/') ||
          relative.startsWith('//') ||
          relative.contains('\\')) {
        throw const FormatException('Expected a same-origin path');
      }
      final result = uri.resolve(relative);
      if (uri.origin != result.origin) {
        throw const FormatException('Expected a same-origin path');
      }
      return result;
    }

    final snapshot = sameOrigin(raw['snapshot']);
    if (!RegExp(r'^/examples/snapshots/[a-f0-9]{40}/.+\.json$')
            .hasMatch(snapshot.path) ||
        snapshot.hasFragment ||
        snapshot.hasQuery) {
      throw const FormatException('Expected a commit-pinned example snapshot');
    }
    final t = raw['t'];
    final view = raw['view'];
    if (t == null || t.isEmpty || view == null || view.isEmpty) {
      throw const FormatException('The link must name a coordinate and view');
    }
    final returnUrl = sameOrigin(raw['return']);
    if (returnUrl.fragment.isEmpty ||
        returnUrl.pathSegments.firstOrNull == 'workbench') {
      throw const FormatException('Expected the example anchor');
    }
    final json = jsonDecode(raw['bindings'] ?? '{}');
    final name = RegExp(r'^[\p{L}_][\p{L}\p{N}_]*$', unicode: true);
    if (json is! Map<String, dynamic> ||
        json.entries.any(
          (entry) =>
              !name.hasMatch(entry.key) ||
              entry.value is! String ||
              (entry.value as String).contains('\n'),
        )) {
      throw const FormatException('Invalid example bindings');
    }
    return ExampleLink(
      snapshot: snapshot,
      coordinate: t,
      view: view,
      bindings: Map.unmodifiable(json.cast<String, String>()),
      returnUrl: returnUrl.replace(
        queryParameters: {...returnUrl.queryParameters, 't': t},
      ),
    );
  }

  final Uri snapshot;
  final String coordinate;
  final String view;
  final Map<String, String> bindings;
  final Uri returnUrl;

  void goBack() => platform.returnToExample(returnUrl);
}

final class SiteStudy {
  const SiteStudy({
    required this.link,
    required this.title,
    required this.revision,
    required this.path,
    required this.readingQuery,
    required this.views,
    required this.initial,
  });

  static Future<SiteStudy?> load(Uri address) async {
    final link = ExampleLink.fromUri(address);
    if (link == null) return null;
    return SiteStudy.decode(link, await platform.fetchSnapshot(link.snapshot));
  }

  static SiteStudy decode(ExampleLink link, String content) {
    final json = jsonDecode(content) as Map<String, dynamic>;
    final revision = link.snapshot.pathSegments[2];
    if (json['version'] != 1 || json['revision'] != revision) {
      throw const FormatException('Wrong example snapshot revision');
    }
    final title = json['title'] as String;
    final path = json['path'] as String;
    final source = json['source'] as String;
    final reading = json['readingQuery'] as String;
    final views = <ViewState>[
      for (final item in (json['views'] as List).cast<Map<String, dynamic>>())
        (
          id: item['id'] as String,
          label: item['label'] as String,
          source: item['source'] as String,
          query: item['query'] as String,
          origin: null,
          spread: null,
          acceptedBindings: null,
        ),
    ];
    final view = views.where((item) => item.id == link.view).firstOrNull;
    if (view == null || title.isEmpty || reading.isEmpty || path.isEmpty) {
      throw const FormatException(
        'The snapshot does not supply this study and view',
      );
    }
    final key = link.coordinate;
    return SiteStudy(
      link: link,
      title: title,
      revision: revision,
      path: path,
      readingQuery: reading,
      views: List.unmodifiable(views),
      initial: (
        model: (
          study: siteStudyId(
            revision: revision,
            path: path,
            view: view.id,
            inputs: link.bindings,
            coordinateKey: link.coordinate,
          ),
          id: 1,
          source: source,
          inputs: link.bindings,
          imports: const [],
        ),
        view: view,
        coordinate: (key: key, display: key, number: double.tryParse(key)),
      ),
    );
  }

  final ExampleLink link;
  final String title;
  final String revision;
  final String path;
  final String readingQuery;
  final List<ViewState> views;
  final TrailContext initial;
}
