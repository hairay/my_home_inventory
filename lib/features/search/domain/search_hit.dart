/// One search result: the item plus where it lives.
class SearchHit {
  final String itemId;
  final String name;

  /// The node the item is directly stored in.
  final String nodeId;

  /// Human-readable breadcrumb of the location, e.g. `書房 / 書櫃`.
  final String locationPath;

  const SearchHit({
    required this.itemId,
    required this.name,
    required this.nodeId,
    required this.locationPath,
  });

  @override
  String toString() =>
      'SearchHit(itemId: $itemId, name: $name, nodeId: $nodeId, '
      'locationPath: $locationPath)';
}
