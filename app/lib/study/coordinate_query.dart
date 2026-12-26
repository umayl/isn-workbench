/// Expands an explicitly requested coordinate argument in a workbench query.
///
/// The read coordinate remains a separate core request field. Parentheses keep
/// rational and negative keys intact when used inside a larger expression.
String coordinateQuery(String query, String coordinate) =>
    query.replaceAll('{coordinate}', '($coordinate)');
