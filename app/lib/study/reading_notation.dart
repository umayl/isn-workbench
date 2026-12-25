/// Display notation from the core's number and expression `display` fields.
/// The pinned core formats the expression; it still uses ASCII operators.
/// This is not a source formatter and must not be used on editable text.
String readingNotation(String display) =>
    display.replaceAll('*', '·').replaceAll('-', '−');
