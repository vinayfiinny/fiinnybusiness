import 'package:flutter/material.dart';

/// Suggestions alongside an ordinary text field. A typed value stays valid
/// without making the user pick a saved record.
class RecordSuggestions<T> extends StatefulWidget {
  const RecordSuggestions({
    super.key,
    required this.controller,
    required this.fieldBuilder,
    required this.matches,
    required this.title,
    required this.onSelected,
    this.detail,
  });

  final TextEditingController controller;
  final Widget Function(FocusNode focus) fieldBuilder;
  final Iterable<T> Function(String query) matches;
  final String Function(T option) title;
  final String Function(T option)? detail;
  final ValueChanged<T> onSelected;

  @override
  State<RecordSuggestions<T>> createState() => _RecordSuggestionsState<T>();
}

class _RecordSuggestionsState<T> extends State<RecordSuggestions<T>> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextFieldTapRegion(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            widget.fieldBuilder(_focus),
            AnimatedBuilder(
              animation: Listenable.merge([_focus, widget.controller]),
              builder: (context, _) {
                final query = widget.controller.text.trim().toLowerCase();
                if (!_focus.hasFocus || query.isEmpty) {
                  return const SizedBox.shrink();
                }
                final options = widget.matches(query).take(5).toList();
                if (options.isEmpty) return const SizedBox.shrink();

                return Card(
                  margin: const EdgeInsets.only(top: 4),
                  child: Column(
                    children: [
                      for (final option in options)
                        ListTile(
                          dense: true,
                          title: Text(widget.title(option),
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: widget.detail == null
                              ? null
                              : Text(widget.detail!(option),
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
                          onTap: () {
                            _focus.unfocus();
                            widget.onSelected(option);
                          },
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      );
}
