/// An edit to a note or page's persisted metadata, usable by editor history.
final class EditorMetadataChange {
  const EditorMetadataChange({
    required this.before,
    required this.after,
    required this.apply,
  });

  final String? before;
  final String? after;
  final void Function(String?) apply;
}
