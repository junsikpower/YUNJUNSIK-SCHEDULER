class ArchiveInsertion {
  final String text;
  final int start;
  const ArchiveInsertion(this.text, this.start);
}

/// Insert, never replace, at the caret. Keep both original fragments intact.
ArchiveInsertion insertArchiveAtCaret(String text, String content, int caret) {
  final at = caret < 0 ? text.length : caret.clamp(0, text.length);
  final left = text.substring(0, at);
  final right = text.substring(at);
  final before = left.isEmpty || left.endsWith('\n\n')
      ? ''
      : left.endsWith('\n')
      ? '\n'
      : '\n\n';
  final after = right.isEmpty || right.startsWith('\n\n')
      ? ''
      : right.startsWith('\n')
      ? '\n'
      : '\n\n';
  return ArchiveInsertion(
    '$left$before$content$after$right',
    at + before.length,
  );
}
