/// A lexical reading of ISN source for highlighting, in either spelling.
///
/// Offsets are UTF-16 code units into the exact source. The lexer never
/// rewrites text and never reports diagnostics: only the core does that.
library;

enum TokenKind {
  space,
  comment,
  number,
  name,
  keyword,
  tag,
  arrow,
  operator,
  superscript,
  open,
  close,
  comma,
  colon,
  unknown,
}

/// What a name means where it stands, as far as the text alone shows.
enum NameRole {
  /// A stream or binding defined at the top level: `height() {` or `r: 10`.
  definition,

  /// An input in a definition's parentheses.
  parameter,

  /// A key in a block: `mark: dot`.
  key,

  /// A name followed by arguments: `cos(…)`.
  call,

  /// `t` or `progress`.
  reserved,

  /// Any other use of a name.
  reference,
}

final class IsnToken {
  const IsnToken(this.kind, this.start, this.end, {this.role});

  final TokenKind kind;
  final int start;
  final int end;
  final NameRole? role;

  IsnToken withRole(NameRole role) => IsnToken(kind, start, end, role: role);

  String of(String source) => source.substring(start, end);

  @override
  String toString() =>
      'IsnToken($kind${role == null ? '' : '/$role'}, '
      '$start, $end)';
}

const subscriptT = '\u209C';
const implies = '\u21D2';
const infinity = '\u221E';
const middleDot = '\u00B7';
const minusSign = '\u2212';

const _superscripts = '⁰¹²³⁴⁵⁶⁷⁸⁹⁻';

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

/// START in isn.ebnf: ASCII letters, `_`, and the LETTER ranges.
bool isNameStart(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F ||
    (c >= 0xC0 && c <= 0xD6) ||
    (c >= 0xD8 && c <= 0xF6) ||
    (c >= 0xF8 && c <= 0x24F) ||
    (c >= 0x391 && c <= 0x3A9) ||
    (c >= 0x3B1 && c <= 0x3C9) ||
    (c >= 0x410 && c <= 0x44F);

bool isNamePart(int c) => isNameStart(c) || _isDigit(c);

/// Splits [source] into tokens covering every code unit, in order.
List<IsnToken> lex(String source) {
  final tokens = <IsnToken>[];
  final n = source.length;
  var i = 0;
  while (i < n) {
    final c = source.codeUnitAt(i);
    final start = i;
    if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xFEFF) {
      while (i < n) {
        final d = source.codeUnitAt(i);
        if (d != 0x20 && d != 0x09 && d != 0x0A && d != 0x0D && d != 0xFEFF) {
          break;
        }
        i++;
      }
      tokens.add(IsnToken(TokenKind.space, start, i));
    } else if (c == 0x2F && i + 1 < n && source.codeUnitAt(i + 1) == 0x2F) {
      while (i < n && source.codeUnitAt(i) != 0x0A) {
        i++;
      }
      if (i > start && source.codeUnitAt(i - 1) == 0x0D) i--;
      tokens.add(IsnToken(TokenKind.comment, start, i));
    } else if (_isDigit(c)) {
      i = _number(source, i);
      tokens.add(IsnToken(TokenKind.number, start, i));
    } else if (isNameStart(c)) {
      while (i < n && isNamePart(source.codeUnitAt(i))) {
        i++;
      }
      // A trailing `_t` is split off as a tag, repeatedly.
      var end = i;
      final tags = <int>[];
      while (end - start >= 2 &&
          source.codeUnitAt(end - 1) == 0x74 &&
          source.codeUnitAt(end - 2) == 0x5F) {
        end -= 2;
        tags.add(end);
      }
      if (end > start) {
        final word = source.substring(start, end);
        tokens.add(
          IsnToken(
            word == 'inf' || word == 'undefined'
                ? TokenKind.keyword
                : TokenKind.name,
            start,
            end,
          ),
        );
      }
      for (final tag in tags.reversed) {
        tokens.add(IsnToken(TokenKind.tag, tag, tag + 2));
      }
    } else {
      i++;
      final kind = switch (source[start]) {
        subscriptT => TokenKind.tag,
        implies => TokenKind.arrow,
        '=' when i < n && source.codeUnitAt(i) == 0x3E => TokenKind.arrow,
        infinity => TokenKind.keyword,
        '+' ||
        '-' ||
        '*' ||
        '/' ||
        '^' ||
        middleDot ||
        minusSign => TokenKind.operator,
        '(' || '[' || '{' => TokenKind.open,
        ')' || ']' || '}' => TokenKind.close,
        ',' => TokenKind.comma,
        ':' => TokenKind.colon,
        final s when _superscripts.contains(s) => TokenKind.superscript,
        _ => TokenKind.unknown,
      };
      if (kind == TokenKind.arrow && source[start] == '=') i++;
      if (kind == TokenKind.superscript) {
        while (i < n && _superscripts.contains(source[i])) {
          i++;
        }
      }
      if (kind == TokenKind.unknown && _isHighSurrogate(c) && i < n) i++;
      tokens.add(IsnToken(kind, start, i));
    }
  }
  return _roles(source, tokens);
}

bool _isHighSurrogate(int c) => c >= 0xD800 && c <= 0xDBFF;

int _number(String s, int i) {
  final n = s.length;
  while (i < n && _isDigit(s.codeUnitAt(i))) {
    i++;
  }
  if (i + 1 < n && s[i] == '.' && _isDigit(s.codeUnitAt(i + 1))) {
    i += 2;
    while (i < n && _isDigit(s.codeUnitAt(i))) {
      i++;
    }
  }
  if (i < n && (s[i] == 'e' || s[i] == 'E')) {
    var j = i + 1;
    if (j < n && (s[j] == '+' || s[j] == '-')) j++;
    if (j < n && _isDigit(s.codeUnitAt(j))) {
      while (j < n && _isDigit(s.codeUnitAt(j))) {
        j++;
      }
      i = j;
    }
  }
  return i;
}

/// Gives each name the role its neighbours show.
List<IsnToken> _roles(String source, List<IsnToken> tokens) {
  final code = [
    for (var i = 0; i < tokens.length; i++)
      if (tokens[i].kind != TokenKind.space &&
          tokens[i].kind != TokenKind.comment)
        i,
  ];
  IsnToken? at(int k) => k >= 0 && k < code.length ? tokens[code[k]] : null;
  String text(IsnToken? t) => t == null ? '' : t.of(source);

  var depth = 0;
  // Depth of the open parenthesis of a definition's inputs, if inside one.
  int? inputs;
  for (var k = 0; k < code.length; k++) {
    final token = tokens[code[k]];
    switch (token.kind) {
      case TokenKind.open:
        depth++;
      case TokenKind.close:
        if (inputs == depth) inputs = null;
        depth = depth > 0 ? depth - 1 : 0;
      case TokenKind.name:
        final word = token.of(source);
        final next = at(k + 1);
        final previous = at(k - 1);
        NameRole role;
        if (word == 't' || word == 'progress') {
          role = NameRole.reserved;
        } else if (inputs != null && inputs == depth) {
          role = NameRole.parameter;
        } else if (depth == 0 &&
            (next?.kind == TokenKind.colon ||
                (text(next) == '(' && _startsLine(source, token.start)))) {
          role = NameRole.definition;
          if (text(next) == '(') inputs = depth + 1;
        } else if (depth > 0 &&
            next?.kind == TokenKind.colon &&
            previous?.kind != TokenKind.close &&
            text(previous) != '[') {
          role = NameRole.key;
        } else if (text(next) == '(') {
          role = NameRole.call;
        } else {
          role = NameRole.reference;
        }
        tokens[code[k]] = token.withRole(role);
      default:
    }
  }
  return tokens;
}

bool _startsLine(String source, int offset) {
  for (var i = offset - 1; i >= 0; i--) {
    final c = source.codeUnitAt(i);
    if (c == 0x0A) return true;
    if (c != 0x20 && c != 0x09 && c != 0x0D && c != 0xFEFF) return false;
  }
  return true;
}
