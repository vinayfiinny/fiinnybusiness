import 'package:flutter/material.dart';

class PageSearchItem {
  PageSearchItem({
    required this.title,
    required this.icon,
    required this.onOpen,
    List<String> keywords = const [],
  })  : _label = title.toLowerCase(),
        _index = [title, ...keywords].join(' ').toLowerCase();

  final String title;
  final IconData icon;
  final VoidCallback onOpen;
  final String _label;
  final String _index;
}

final _whitespace = RegExp(r'\s+');

/// The catalog is small and local. Favor visible page names over aliases.
List<PageSearchItem> matchPages(List<PageSearchItem> pages, String query) {
  final normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) return pages;
  final terms = normalized.split(_whitespace);
  final phrase = terms.join(' ');
  final exact = <PageSearchItem>[];
  final prefixes = <PageSearchItem>[];
  final titleMatches = <PageSearchItem>[];
  final keywordMatches = <PageSearchItem>[];
  for (final page in pages) {
    if (page._label == phrase) {
      exact.add(page);
    } else if (page._label.startsWith(phrase)) {
      prefixes.add(page);
    } else if (terms.every(page._label.contains)) {
      titleMatches.add(page);
    } else if (terms.every(page._index.contains)) {
      keywordMatches.add(page);
    }
  }
  return [...exact, ...prefixes, ...titleMatches, ...keywordMatches];
}

/// The active shell supplies destinations from its existing navigation gates.
class PageSearchScope extends InheritedWidget {
  const PageSearchScope({super.key, required this.pages, required super.child});

  final List<PageSearchItem> pages;

  static List<PageSearchItem> pagesOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageSearchScope>()?.pages ??
      const [];

  @override
  bool updateShouldNotify(PageSearchScope oldWidget) =>
      pages != oldWidget.pages;
}

class PageSearchButton extends StatefulWidget {
  const PageSearchButton({super.key, this.color});

  final Color? color;

  @override
  State<PageSearchButton> createState() => _PageSearchButtonState();
}

class _PageSearchButtonState extends State<PageSearchButton> {
  final _pagesChanged = ValueNotifier(0);
  List<PageSearchItem> _pages = const [];
  SearchController? _activeSearch;
  bool _selected = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pages = PageSearchScope.pagesOf(context);
    final search = _activeSearch;
    if (search != null && search.isAttached && search.isOpen) {
      // Results live in a separate route, outside the shell's inherited scope.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pagesChanged.value++;
      });
    }
  }

  @override
  void dispose() {
    _pagesChanged.dispose();
    super.dispose();
  }

  void _open(SearchController search) {
    if (search.isOpen) return;
    _selected = false;
    _activeSearch = search;
    search.clear();
    search.openView();
  }

  void _select(PageSearchItem item) {
    final search = _activeSearch;
    if (!mounted ||
        search == null ||
        !search.isAttached ||
        !search.isOpen ||
        _selected) {
      return;
    }
    // Recheck the latest destinations if access changed while search was open.
    final selected =
        _pages.where((page) => page.title == item.title).firstOrNull;
    if (selected == null) return;
    _selected = true;
    search.closeView(null);
    selected.onOpen();
  }

  @override
  Widget build(BuildContext context) {
    if (_pages.isEmpty) return const SizedBox.shrink();
    return SearchAnchor(
      isFullScreen: true,
      viewHintText: 'Search pages',
      textInputAction: TextInputAction.search,
      builder: (context, search) => IconButton(
        tooltip: 'Search pages',
        icon: Icon(Icons.search_rounded, color: widget.color),
        onPressed: () => _open(search),
      ),
      viewOnSubmitted: (query) {
        if (query.trim().isEmpty) return;
        final first = matchPages(_pages, query).firstOrNull;
        if (first != null) _select(first);
      },
      suggestionsBuilder: (context, search) => [
        ValueListenableBuilder(
          valueListenable: _pagesChanged,
          builder: (context, _, __) {
            final results = matchPages(_pages, search.text);
            if (results.isEmpty) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Semantics(
                  liveRegion: true,
                  child: const Text('No matching pages'),
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final page in results)
                  ListTile(
                    leading: Icon(page.icon),
                    title: Text(page.title),
                    onTap: () => _select(page),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
