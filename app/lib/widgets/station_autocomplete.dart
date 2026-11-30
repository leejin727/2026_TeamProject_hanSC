import 'package:flutter/material.dart';

import '../api/api_client.dart';
import 'language_selector.dart';

class StationAutocomplete extends StatefulWidget {
  const StationAutocomplete({
    super.key,
    required this.controller,
    required this.textInputAction,
    required this.decoration,
    this.cursorColor,
    this.style,
    this.onChanged,
    this.onSubmitted,
    this.onStationSelected,
    this.api,
  });

  final TextEditingController controller;
  final TextInputAction textInputAction;
  final InputDecoration decoration;
  final Color? cursorColor;
  final TextStyle? style;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onStationSelected;
  final ApiClient? api;

  @override
  State<StationAutocomplete> createState() => _StationAutocompleteState();
}

class _StationAutocompleteState extends State<StationAutocomplete> {
  final _focusNode = FocusNode();

  ApiClient get _api => widget.api ?? apiClient;

  String _displayName(String id) {
    final lang = LanguageSettings.selected.value == AppLanguage.korean
        ? 'ko'
        : 'en';
    return _api.cachedStationName(id, lang) ?? id;
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String? selectedId;
    return RawAutocomplete<String>(
      textEditingController: widget.controller,
      focusNode: _focusNode,
      optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
      displayStringForOption: _displayName,
      optionsBuilder: (value) async {
        try {
          final ids = await _api.matchingStationIds(value.text);
          return ids.take(6);
        } catch (_) {
          // 서버 연결이 안 되어도 입력칸에는 직접 입력할 수 있습니다.
          return const <String>[];
        }
      },
      onSelected: (id) {
        selectedId = id;
        widget.onStationSelected?.call(id);
      },
      fieldViewBuilder: (context, controller, focusNode, selectHighlighted) {
        return TextField(
          controller: controller,
          focusNode: focusNode,
          textInputAction: widget.textInputAction,
          decoration: widget.decoration,
          cursorColor: widget.cursorColor,
          style: widget.style,
          onChanged: widget.onChanged,
          onEditingComplete: () {},
          onSubmitted: (value) {
            selectedId = null;
            selectHighlighted();
            if (selectedId != null &&
                (widget.onStationSelected != null ||
                    _api.cachedStationId(value) != selectedId)) {
              return;
            }
            if (widget.textInputAction == TextInputAction.next) {
              focusNode.nextFocus();
            } else {
              focusNode.unfocus();
            }
            widget.onSubmitted?.call(controller.text);
          },
        );
      },
      optionsViewBuilder: (context, select, options) {
        final ids = options.toList();
        final highlighted = AutocompleteHighlightedOption.of(context);
        return Material(
          color: Colors.white,
          elevation: 4,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: ListView.builder(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            itemCount: ids.length,
            itemBuilder: (context, index) {
              final id = ids[index];
              final isHighlighted = index == highlighted;
              return InkWell(
                onTap: () => select(id),
                child: Ink(
                  color: isHighlighted
                      ? Theme.of(context).colorScheme.primaryContainer
                      : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(_displayName(id)),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
